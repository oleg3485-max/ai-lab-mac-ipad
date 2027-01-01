import Foundation
import CryptoKit
import Darwin
import MLX
import Metal

enum GemmaFault: Error { case schema, integrity, unsafe(String), identity, drain, sequence, io, expired }
let GiB:UInt64=1073741824
func gkv(_ layer:Int)->UInt64 { layer%6==5 ? UInt64(2*2*512*320*2) : UInt64(2*8*256*320*2) }
func gneed(_ b:Bool,_ e:GemmaFault = .schema)throws { if !b { throw e } }
func gsync(){MLX.Stream.cpu.synchronize();MLX.Stream.gpu.synchronize();Memory.clearCache();MLX.Stream.gpu.synchronize()}
func gsha(_ d:Data)->String {SHA256.hash(data:d).map{String(format:"%02x",$0)}.joined()}
func gjson(_ object:[String:Any],_ url:URL)throws {let d=try JSONSerialization.data(withJSONObject:object,options:[.sortedKeys]);try d.write(to:url,options:.atomic)}
func gfootprint()->UInt64? {var v=task_vm_info_data_t();var n=mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size/MemoryLayout<integer_t>.size);let rc=withUnsafeMutablePointer(to:&v){$0.withMemoryRebound(to:integer_t.self,capacity:1){task_info(mach_task_self_,task_flavor_t(TASK_VM_INFO),$0,&n)}};return rc==KERN_SUCCESS ? UInt64(v.phys_footprint):nil}
func gread(_ fd:Int32,_ pos:Int,_ size:Int)throws->Data {try gneed(size>0 && size<=1024*1024 && pos>=0);var d=Data(count:size);try d.withUnsafeMutableBytes{(r:UnsafeMutableRawBufferPointer)in var n=0;while n<size {let k=Darwin.pread(fd,r.baseAddress!.advanced(by:n),size-n,off_t(pos+n));if k<0 && errno==EINTR{continue};try gneed(k>0,.io);n+=k}};return d}
struct GemmaPackage:Codable {let name,sha256:String;let bytes,payloadBytes,tensors:Int}
struct GemmaManifest:Codable {let status:String,count:Int,packages:[GemmaPackage];static let pin="4944973e32cdda4805337344458835aa10a04da4bfd13e6e59d93b545f768488";static func read(_ root:URL)throws->GemmaManifest{let d=try Data(contentsOf:root.appendingPathComponent("MANIFEST.json"));try gneed(gsha(d)==pin,.integrity);let m=try JSONDecoder().decode(Self.self,from:d);try gneed(m.status=="PASS_EXACT_LOCAL_PACKAGES" && m.count==31 && m.packages.map(\.name)==(0..<30).map{String(format:"L%02d.safetensors",$0)}+["HEAD.safetensors"]);return m}}
struct GemmaHeader: Decodable {let dtype:String,shape:[Int],data_offsets:[Int]}
enum GemmaPackageLoader {
 static func id(_ fd:Int32,_ url:URL,_ bytes:Int)throws->[Int64]{var a=stat(),b=stat();try gneed(fstat(fd,&a)==0 && lstat(url.path,&b)==0 && (a.st_mode&S_IFMT)==S_IFREG && (b.st_mode&S_IFMT)==S_IFREG && a.st_size==bytes && b.st_size==bytes && a.st_ino==b.st_ino && a.st_dev==b.st_dev,.integrity);return [Int64(a.st_dev),Int64(a.st_ino),Int64(a.st_size),Int64(a.st_mtimespec.tv_sec),Int64(a.st_mtimespec.tv_nsec),Int64(a.st_ctimespec.tv_sec),Int64(a.st_ctimespec.tv_nsec)]}
 static func load(_ p:GemmaPackage,root:URL,check:GemmaMath.Guard)throws->[String:MLXArray]{
  try check("package prospect",UInt64(2*p.payloadBytes));let url=root.appendingPathComponent(p.name);let fd=Darwin.open(url.path,O_RDONLY|O_NOFOLLOW);try gneed(fd>=0,.io);defer{Darwin.close(fd)};let binding=try id(fd,url,p.bytes);func verify()throws{try gneed(try id(fd,url,p.bytes)==binding,.integrity)}
  var file=SHA256(),pos=0;while pos<p.bytes {try check("package SHA",1024*1024);try verify();let n=min(1024*1024,p.bytes-pos);file.update(data:try gread(fd,pos,n));pos+=n};try gneed(file.finalize().map{String(format:"%02x",$0)}.joined()==p.sha256,.integrity);try verify()
  let length=try gread(fd,0,8).withUnsafeBytes{$0.loadUnaligned(as:UInt64.self).littleEndian};try gneed(length>0 && length<=1024*1024);let base=8+Int(length);let h=try JSONDecoder().decode([String:GemmaHeader].self,from:gread(fd,8,Int(length)));try gneed(h.count==p.tensors)
  // Independently materialize and compare each tensor against the same immutable package bytes.
  let w=try loadArrays(url:url,stream:.cpu);try gneed(Set(w.keys)==Set(h.keys),.integrity);var last=0
  for (name,t) in h.sorted(by:{$0.value.data_offsets[0]<$1.value.data_offsets[0]}) {
   guard let a=w[name],t.data_offsets.count==2,t.data_offsets[0]==last,t.data_offsets[1]>last,t.data_offsets[1]<=p.payloadBytes else{throw GemmaFault.schema};let n=t.data_offsets[1]-last;let dtype:DType;switch t.dtype{case "U32":dtype = .uint32;case "BF16":dtype = .bfloat16;default:throw GemmaFault.schema};try gneed(a.shape==t.shape && a.dtype==dtype && a.nbytes==n,.integrity)
   try check("tensor materialize \(name)",UInt64(n));eval(a);MLX.Stream.cpu.synchronize();try check("tensor verify",1024*1024)
   var expected=SHA256(),i=0;while i<n {try check("tensor SHA",1024*1024);let c=min(1024*1024,n-i);expected.update(data:try gread(fd,base+last+i,c));i+=c};let actual=a.asData(access:.noCopyIfContiguous);try gneed(actual.data.count==n && actual.shape==t.shape && SHA256.hash(data:actual.data)==expected.finalize(),.integrity);last=t.data_offsets[1];try verify()
  };try gneed(last==p.payloadBytes && base+last==p.bytes,.integrity);gsync();return w
 }
}
final class GemmaResidentSegment {
 let layers:[Int],root:URL,manifest:GemmaManifest,check:GemmaMath.Guard,audit:(String,[String:Any])throws->Void
 private var held=[Int:[String:MLXArray]](),caches=[Int:GemmaMath.Cache](),offset=0,faulted=false,baseline=0
 private var activation:GemmaMath.Activation?
 init(_ ids:[Int],root:URL,manifest:GemmaManifest,check:@escaping GemmaMath.Guard,audit:@escaping(String,[String:Any])throws->Void)throws {try gneed(!ids.isEmpty && ids==Array(ids.first!...ids.last!) && ids.allSatisfy{(0..<30).contains($0)});layers=ids;self.root=root;self.manifest=manifest;self.check=check;self.audit=audit}
 func load()throws {try gneed(held.isEmpty && caches.isEmpty && !faulted);do {for l in layers {let t=ProcessInfo.processInfo.systemUptime;held[l]=try GemmaPackageLoader.load(manifest.packages[l],root:root,check:check);try audit("resident",["layer":l,"active":Memory.snapshot().activeMemory,"seconds":ProcessInfo.processInfo.systemUptime-t]);try check("resident layer",0)};baseline=Memory.snapshot().activeMemory;try gneed(held.count==layers.count && baseline>=layers.reduce(0,{$0+manifest.packages[$1].payloadBytes}),.drain)}catch{faulted=true;held.removeAll();gsync();throw error}}
 func forward(_ input:MLXArray,position:Int)throws->MLXArray {try gneed(!faulted && held.count==layers.count && position==offset && input.dtype == .bfloat16 && input.ndim==3 && input.shape==[1,input.dim(1),2816] && offset+input.dim(1)<=GemmaMath.cap,.sequence);let count=input.dim(1);var x=input;do{if activation==nil{activation=GemmaMath.makeActivation()};try gneed(activation != nil,.integrity);if offset==0 {let v=x.asType(.float32).asArray(Float.self);try audit("diagnostic_input",["firstLayer":layers.first!,"count":v.count,"sha256":gsha(v.withUnsafeBytes{Data($0)})])};for layer in layers {guard let w=held[layer],(caches[layer]?.k.dim(2) ?? 0)==offset else{throw GemmaFault.sequence};let t=ProcessInfo.processInfo.systemUptime;let (y,kv)=try GemmaMath.block(x,w,layer:layer,cache:caches[layer],guardCheck:check,retainedActivation:activation);x=y;caches[layer]=kv;let tBlock=ProcessInfo.processInfo.systemUptime;gsync();let tSync=ProcessInfo.processInfo.systemUptime;try check("layer complete",0);let tGuard=ProcessInfo.processInfo.systemUptime;let v=x.asType(.float32).asArray(Float.self);let tRead=ProcessInfo.processInfo.systemUptime;let h=gsha(v.withUnsafeBytes{Data($0)});let tHash=ProcessInfo.processInfo.systemUptime;try audit("diagnostic_hidden",["layer":layer,"offset":offset,"tokenCount":count,"count":v.count,"sha256":h]);let tAudit=ProcessInfo.processInfo.systemUptime;try audit("layer",["layer":layer,"offset":offset,"count":count,"seconds":tAudit-t,"active":Memory.snapshot().activeMemory,"profileBlockSeconds":tBlock-t,"profileSyncSeconds":tSync-tBlock,"profileGuardSeconds":tGuard-tSync,"profileReadbackSeconds":tRead-tGuard,"profileHashSeconds":tHash-tRead,"profileDiagnosticAuditSeconds":tAudit-tHash])};try gneed(x.asType(.float32).asArray(Float.self).allSatisfy{$0.isFinite},.integrity);offset+=count;return x}catch{faulted=true;throw error}}
 func reset()throws {try gneed(!faulted && held.count==layers.count && offset>0,.sequence);caches.removeAll();activation=nil;offset=0;gsync();let m=Memory.snapshot();try audit("reset_accounting",["baseline":baseline,"active":m.activeMemory,"cache":m.cacheMemory]);try gneed(m.activeMemory==baseline && m.cacheMemory==0,.drain)}
 func clear(){faulted=true;caches.removeAll();activation=nil;held.removeAll();gsync()}
 var resident:Int{held.count};var position:Int{offset};var residentBaseline:Int{baseline}
}
