import Foundation
import CryptoKit
import Darwin
import Metal
import MLX


func exactBoundary(_ values:[Float], _ expected:Data, _ label:String, _ audit:(String,[String:Any])throws->Void)throws {
 let actual=values.withUnsafeBytes{Data($0)};try gneed(actual.count==expected.count && expected.count%4==0,.integrity)
 let ref=expected.withUnsafeBytes{(r:UnsafeRawBufferPointer) in Array(r.bindMemory(to:Float.self))};var bad=0,first = -1;var ma:Float=0
 for i in values.indices {if values[i].bitPattern != ref[i].bitPattern {bad+=1;if first<0{first=i};if values[i].isFinite && ref[i].isFinite{ma=max(ma,abs(values[i]-ref[i]))}}}
 try audit("exact_boundary",["label":label,"count":values.count,"mismatch":bad,"firstDifferingIndex":first,"maxAbs":ma,"actualSHA":gsha(actual),"expectedSHA":gsha(expected)])
 try gneed(actual==expected,.unsafe("exact boundary mismatch \(label)"))
}

struct GemmaMacConfig:Codable {let epoch:String,requestID:String,layout:[Int],prompts:[[Int32]],eosIDs:[Int],maxTokens:Int,coldBytes:UInt64;let grantFiles:[String];let proResidentCount:Int;let warmMaxTurns:Int;let admissionReserveGiB:Double;let referenceKVPath:String?;let referencePromptIDs:[Int32];let referenceTokenPrefix:[Int32]}
struct WarmMacTurn: Codable {
 let epoch:String,requestID:String,sequence:Int,prompt:[Int32],maxTokens:Int,referenceKVPath:String?,referencePromptIDs:[Int32],referenceTokenPrefix:[Int32]
 func validate(_ expectedEpoch:String,_ ordinal:Int)throws {
  try gneed(epoch==expectedEpoch && UUID(uuidString:requestID)?.uuidString.lowercased()==requestID && sequence==ordinal+1 && !prompt.isEmpty && prompt.allSatisfy{(0..<262144).contains($0)} && (1...1024).contains(maxTokens) && prompt.count<=1537 && prompt.count+maxTokens-1<=2048 && (referenceKVPath==nil ? referencePromptIDs.isEmpty && referenceTokenPrefix.isEmpty : referencePromptIDs==prompt && !referenceTokenPrefix.isEmpty),.identity)
 }
}
struct GemmaProSample:Decodable{let epoch:String,pid:Int32,time:Double,guard_gib:Double,pressure:Int,safe:Bool}
final class GemmaMacGuard {
 let file:URL,epoch:String,device:MTLDevice,expiry:Double;let admissionReserveGiB:Double
 private let metricsLock=NSLock();private var metrics=[String:[String:UInt64]]()
 func snapshot()->[String:[String:UInt64]]{metricsLock.lock();defer{metricsLock.unlock()};return metrics}
 init(_ file:URL,_ epoch:String,_ expiry:Double,_ admissionReserveGiB:Double)throws{guard let d=MTLCreateSystemDefaultDevice()else{throw GemmaFault.unsafe("Metal missing")};try gneed(admissionReserveGiB==0.5,.identity);self.admissionReserveGiB=admissionReserveGiB;self.file=file;self.epoch=epoch;self.expiry=expiry;device=d}
 func check(_ stage:String,_ next:UInt64)throws {let s=try JSONDecoder().decode(GemmaProSample.self,from:Data(contentsOf:file));let age=Date().timeIntervalSince1970-s.time;let reserve=UInt64(((stage=="cold admission" || stage=="Pro streamed layer prospect") ? admissionReserveGiB:5.25)*Double(GiB)),avail=UInt64(max(0,s.guard_gib)*Double(GiB)),alloc=UInt64(device.currentAllocatedSize),cap=UInt64(device.recommendedMaxWorkingSetSize)*8/10;if stage != "base" {metricsLock.lock();let old=metrics[stage] ?? ["count":0,"minAvailable":UInt64.max,"maxNext":0,"minMargin":UInt64.max,"reserve":reserve];let margin=avail>=reserve && next<=avail-reserve ? avail-reserve-next:0;metrics[stage]=["count":old["count"]!+1,"minAvailable":min(old["minAvailable"]!,avail),"maxNext":max(old["maxNext"]!,next),"minMargin":min(old["minMargin"]!,margin),"reserve":reserve];metricsLock.unlock()};try gneed(s.epoch==epoch && s.pid==getpid() && s.safe && s.pressure==1 && age>=0 && age<2 && Date().timeIntervalSince1970<expiry && avail>=UInt64(5.25*Double(GiB)) && avail>=reserve && next<=avail-reserve && alloc<=cap && next<=cap-alloc,.unsafe("\(stage): Pro avail=\(avail), metal=\(alloc), cap=\(cap), next=\(next), age=\(age)"))}
}
@main struct GemmaMacRunnerHybrid {
 static func disk()->UInt64?{var r=rusage_info_v3();let rc=withUnsafeMutablePointer(to:&r){p in p.withMemoryRebound(to:rusage_info_t?.self,capacity:1){proc_pid_rusage(getpid(),RUSAGE_INFO_V3,$0)}};return rc==0 ? r.ri_diskio_bytesread:nil}
 static func run(_ root:URL,_ work:URL)throws {
  let ready=work.appendingPathComponent("CONFIG.json"),deadline=ProcessInfo.processInfo.systemUptime+120;try gjson(["pid":getpid(),"phase":"WAIT_CONFIG","time":Date().timeIntervalSince1970],work.appendingPathComponent("MAC_READY.json"));while !FileManager.default.fileExists(atPath:ready.path){try gneed(ProcessInfo.processInfo.systemUptime<deadline,.expired);Thread.sleep(forTimeInterval:0.1)}
  let config=try JSONDecoder().decode(GemmaMacConfig.self,from:Data(contentsOf:ready));try gneed(UUID(uuidString:config.requestID)?.uuidString.lowercased()==config.requestID && config.layout==[18,12] && config.proResidentCount==18 && config.grantFiles.count==1 && config.prompts.count==1 && config.warmMaxTurns==3 && config.admissionReserveGiB==0.5 && config.prompts.allSatisfy{!$0.isEmpty && $0.allSatisfy{(0..<262144).contains($0)} && $0.count<=1537 && $0.count+config.maxTokens-1<=2048} && (config.referenceKVPath==nil ? config.referencePromptIDs.isEmpty && config.referenceTokenPrefix.isEmpty : config.referencePromptIDs==config.prompts[0] && !config.referenceTokenPrefix.isEmpty) && (1...1024).contains(config.maxTokens) && config.eosIDs==[1,106,50]);let manifest=try GemmaManifest.read(root);let cancelPath=work.appendingPathComponent("CANCEL.json");let auditPath=work.appendingPathComponent("MAC_AUDIT.jsonl");var currentRequest:Int32=0;func audit(_ k:String,_ v:[String:Any])throws{try gaudit(auditPath,k,v.merging(["request":currentRequest],uniquingKeysWith:{_,b in b}))}
  var grants=[(GemmaGrant,Data)]();for file in config.grantFiles {try gneed(file==URL(fileURLWithPath:file).lastPathComponent);let raw=try Data(contentsOf:work.appendingPathComponent(file)),g=try JSONDecoder().decode(GemmaGrant.self,from:raw);try g.validate(getpid(),worker:false);try gneed(g.version==3 && g.warmMaxTurns==config.warmMaxTurns && g.layout==config.layout && g.epoch==config.epoch && g.promptCounts==config.prompts.map(\.count) && g.eosIDs==config.eosIDs && g.maxTokens==config.maxTokens);grants.append((g,raw))};try gneed(grants.map{$0.0.role}==(config.layout.count==2 ? ["ipad"]:["ipad","phone"]))
  let guarder=try GemmaMacGuard(work.appendingPathComponent("PRO_HEARTBEAT.json"),config.epoch,grants.map{$0.0.expires}.min()!,config.admissionReserveGiB);func base()throws{try gneed(!FileManager.default.fileExists(atPath:cancelPath.path),.unsafe("local chat cancelled"));try guarder.check("base",0)};defer{try? gjson(["phaseMetrics":guarder.snapshot()],work.appendingPathComponent("PHASE_GUARD_LEDGER.json"))};var controls=[GemmaTCPChannel](),leases=[GemmaLease](),channels=[GemmaTCPChannel]();defer{leases.forEach{$0.stop(false)};channels.forEach{$0.close()};controls.forEach{$0.close()}}
  func waitStatus(_ g:GemmaGrant,_ phase:String)throws{let end=ProcessInfo.processInfo.systemUptime+90,u=work.appendingPathComponent("\(g.role)_\(phase).json");while true{try base();try gneed(ProcessInfo.processInfo.systemUptime<end,.expired);if let raw=try? Data(contentsOf:u),let v=try? JSONSerialization.jsonObject(with:raw) as? [String:Any],v["epoch"] as? String==g.epoch,v["phase"] as? String==phase,(v["pid"] as? NSNumber)?.int32Value==g.workerPID{return};Thread.sleep(forTimeInterval:0.1)}}
  for (g,raw) in grants{let lease=GemmaLease();let c=try gchannel(g,raw:raw,rank:0,control:true,ready:{},waitReady:{try waitStatus(g,"CONTROL_LISTENER")},check:base);controls.append(c);leases.append(lease);gheartbeat(c,lease:lease,baseCheck:base)}
  func check()throws{try base();for l in leases{try l.check()}}
  for (g,raw) in grants {let c=try gchannel(g,raw:raw,rank:0,control:false,ready:{},waitReady:{try waitStatus(g,"DATA_LISTENER")},check:check);channels.append(c)}
  for c in channels{try c.probe100(check:check,audit:audit)}
  func guarded(_ stage:String,_ next:UInt64)throws{try check();try guarder.check(stage,next)}
  let ids=Array(0..<config.proResidentCount),required=UInt64(ids.reduce(manifest.packages.last!.payloadBytes){$0+manifest.packages[$1].payloadBytes})+(0..<config.layout[0]).reduce(UInt64(0)){$0+gkv($1)}+GiB;try gneed(config.coldBytes>=required+UInt64(config.admissionReserveGiB*Double(GiB)),.unsafe("understated cold plan"));for _ in 0..<4{try guarded("cold admission",required);Thread.sleep(forTimeInterval:0.2)}
  let start=ProcessInfo.processInfo.systemUptime;var head=try GemmaPackageLoader.load(manifest.packages.last!,root:root,check:guarded);let segment=try GemmaResidentSegment(ids,root:root,manifest:manifest,check:guarded,audit:audit);defer{segment.clear();head.removeAll();gsync()};try segment.load();var pins=[Int:[Int64]]();for i in config.proResidentCount..<config.layout[0]{let p=manifest.packages[i],u=root.appendingPathComponent(p.name),fd=Darwin.open(u.path,O_RDONLY|O_NOFOLLOW);try gneed(fd>=0,.io);defer{Darwin.close(fd)};let pin=try GemmaPackageLoader.id(fd,u,p.bytes);var h=SHA256(),pos=0;while pos<p.bytes{try guarded("Pro streamed SHA",1024*1024);let n=min(1024*1024,p.bytes-pos);h.update(data:try gread(fd,pos,n));pos+=n};try gneed(h.finalize().map{String(format:"%02x",$0)}.joined()==p.sha256 && (try GemmaPackageLoader.id(fd,u,p.bytes))==pin,.integrity);pins[i]=pin}
  let clusterResident=config.proResidentCount+config.layout.dropFirst().reduce(0,+),clusterStreamed=30-clusterResident
  let p=GemmaTCPChannel.Position(request:2,step:-1,offset:0,count:0);for (i,c) in channels.enumerated(){let b=try c.receive("RESIDENT",p,4,check:check);let n=Int(b.withUnsafeBytes{$0.loadUnaligned(as:Int32.self)});try gneed(n==config.layout[i+1],.integrity);try c.send("READY_ACK",p,Data(),check:check)};let cold=ProcessInfo.processInfo.systemUptime-start;try audit("placement",["resident":clusterResident,"streamed":clusterStreamed,"layout":config.layout,"coldSeconds":cold,"diskReadBytes":disk() ?? 0]);var all=[[String:Any]]()
  var state=try WarmTurnState(first:WarmTurn(count:config.prompts[0].count,cap:config.maxTokens),maxTurns:config.warmMaxTurns)
  let first=WarmMacTurn(epoch:config.epoch,requestID:config.requestID,sequence:1,prompt:config.prompts[0],maxTokens:config.maxTokens,referenceKVPath:config.referenceKVPath,referencePromptIDs:config.referencePromptIDs,referenceTokenPrefix:config.referenceTokenPrefix)
  var seen=Set<String>();var remoteBaseline:UInt64?
  while state.phase == .waiting {
   let ordinal=state.completed,req=state.nextRequest,pos=GemmaTCPChannel.Position(request:req,step:-1,offset:0,count:0)
   var turn:WarmMacTurn?
   if ordinal==0{turn=first}else{
    let next=work.appendingPathComponent("TURN_\(req).json"),close=work.appendingPathComponent("CLOSE_WARM.json"),idleEnd=ProcessInfo.processInfo.systemUptime+25
    try gjson(["epoch":config.epoch,"phase":"WARM_WAITING","nextRequest":req,"completed":ordinal,"idleSeconds":25,"active":Memory.snapshot().activeMemory,"cache":Memory.snapshot().cacheMemory],work.appendingPathComponent("WARM_WAITING.json"))
    while ProcessInfo.processInfo.systemUptime<idleEnd {
     try guarded("warm idle",0)
     if FileManager.default.fileExists(atPath:close.path){break}
     if FileManager.default.fileExists(atPath:next.path){
      let fd=Darwin.open(next.path,O_RDONLY|O_NOFOLLOW);try gneed(fd>=0,.io);defer{Darwin.close(fd)};var st=stat();try gneed(fstat(fd,&st)==0 && (st.st_mode&S_IFMT)==S_IFREG && st.st_uid==getuid() && st.st_mode&0o077==0 && st.st_size>0 && st.st_size<=65536,.integrity)
      let raw=try gread(fd,0,Int(st.st_size));turn=try JSONDecoder().decode(WarmMacTurn.self,from:raw);break
     };Thread.sleep(forTimeInterval:0.1)
    }
   }
   guard let job=turn else{
    let close=try WarmTurn(count:0,cap:0);try state.command(close,request:req)
    for c in channels{try c.send("WARM_TURN",pos,close.payload,check:check);let ack=try c.receive("WARM_TURN_ACK",pos,8,check:check);try gneed(ack==close.payload,.integrity)}
    break
   }
   try job.validate(config.epoch,ordinal);try gneed(seen.insert(job.requestID).inserted && segment.position==0,.identity)
   let cmd=try WarmTurn(count:job.prompt.count,cap:job.maxTokens);try state.command(cmd,request:req)
   for c in channels{try c.send("WARM_TURN",pos,cmd.payload,check:check);let ack=try c.receive("WARM_TURN_ACK",pos,8,check:check);try gneed(ack==cmd.payload,.integrity)}
   currentRequest=req;let prompt=job.prompt,begin=ProcessInfo.processInfo.systemUptime,readBefore=disk() ?? 0,eventPath=work.appendingPathComponent("EVENTS_\(job.requestID).jsonl")
   try gneed(!FileManager.default.fileExists(atPath:eventPath.path),.identity)
   var chunkState=try ChunkedPrefillState(inputCount:prompt.count,maxTokens:job.maxTokens),tokens=[Int32](),times=[Double]()
   try gneed(config.proResidentCount==config.layout[0] && clusterStreamed==0,.identity)
   try gaudit(eventPath,"begin",["id":job.requestID,"sequence":ordinal+1,"warm":ordinal>0,"promptTokens":prompt.count])
   let split=prompt.count>ChunkedPrefillState.chunkCap
   if split {setenv("GEMMA_CANONICAL_MODE","Gemma4-ref-M6-unchunked-2048-v5",1);setenv("GEMMA_LOGICAL_PREFILL_M",String(prompt.count),1)}
   else {setenv("GEMMA_CANONICAL_MODE","Gemma4-ref-M6-12core-ctx320-v2",1);unsetenv("GEMMA_LOGICAL_PREFILL_M")}
   defer{setenv("GEMMA_CANONICAL_MODE","Gemma4-ref-M6-12core-ctx320-v2",1);unsetenv("GEMMA_LOGICAL_PREFILL_M")}
   let frames=try chunkState.prefillFrames()
   func posFor(_ f:ChunkFrame)->GemmaTCPChannel.Position{.init(request:req,step:Int32(f.step),offset:Int32(f.offset),count:Int32(f.count))}
   func boundary(_ x:MLXArray,_ layer:String,_ step:Int)throws {
    if step<job.referenceTokenPrefix.count,let ref=job.referenceKVPath {let u=URL(fileURLWithPath:ref).appendingPathComponent(String(format:"STEP_%02d/HIDDEN_%@.f32",step,layer));let full=try Data(contentsOf:u);try gneed(full.count==x.dim(1)*2816*4,.integrity);try exactBoundary(x.asType(.float32).asArray(Float.self),full,layer+(step==0 ? " full prefill":" decode"),audit)}
   }
   func readToken(_ x:MLXArray,_ step:Int)throws->Int32 {
    let logits=try GemmaHead.logits(x,head).asType(.float32).asArray(Float.self);try gneed(logits.count==GemmaMath.vocab && logits.allSatisfy{$0.isFinite},.integrity)
    if step<job.referenceTokenPrefix.count,let ref=job.referenceKVPath {try gneed(prompt==job.referencePromptIDs,.identity);let data=try Data(contentsOf:URL(fileURLWithPath:ref).appendingPathComponent(String(format:"STEP_%02d/LOGITS.f32",step)));let actual=logits.withUnsafeBytes{Data($0)};try exactBoundary(logits,data,"logits",audit);try audit("exact_distributed_logits",["count":logits.count,"sha256":gsha(actual)])}
    return Int32(logits.enumerated().max(by:{$0.element<$1.element})!.offset)
   }
   func commit(_ id:Int32,_ frame:ChunkFrame)throws{
    let step=tokens.count;gsync();try gneed((0..<262144).contains(Int(id)),.integrity);if step<job.referenceTokenPrefix.count{try gneed(id==job.referenceTokenPrefix[step],.integrity)}
    let stop=config.eosIDs.contains(Int(id)) || step+1==job.maxTokens;for c in channels{_=try c.decision(Int(id),pos:posFor(frame),stop:stop,check:check)}
    try chunkState.decision(token:Int(id),stop:stop,frame:frame);tokens.append(id);times.append(ProcessInfo.processInfo.systemUptime-begin);try audit("token",["request":req,"step":step,"id":id,"elapsed":times.last!,"resident":clusterResident,"streamed":clusterStreamed,"diskReadBytes":disk() ?? 0]);try gaudit(eventPath,"token",["id":id,"step":step,"elapsed":times.last!])
   }
   let firstID=try autoreleasepool {
    try guarded("prefill segment transport",64*1024*1024)
    var x=try GemmaHead.embedding(prompt,head);x=try segment.forward(x,position:0,logicalPrefill:split ? prompt.count:nil);try boundary(x,"L17",0)
    for c in channels {
     for f in frames {let z=x[.ellipsis,f.offset..<f.offset+f.count,0...];_=try c.transmit(z,source:0,pos:posFor(f),check:check);try chunkState.complete(f)}
     var pieces=[MLXArray]();try guarded("prefill segment reassembly",64*1024*1024)
     for f in frames {guard let z=try c.transmit(nil,source:1,pos:posFor(f),check:check)else{throw GemmaFault.schema};pieces.append(z)}
     x=concatenated(pieces,axis:1);eval(x);pieces.removeAll()
    }
    try gneed(x.shape==[1,prompt.count,2816],.sequence);try boundary(x,"L29",0);return try readToken(x,0)
   }
   guard let last=frames.last else{throw GemmaFault.schema};try commit(firstID,last)
   while chunkState.phase != .finished {
    try check();let f=try chunkState.next(),step=tokens.count;try gneed(f.kind == .decode,.sequence)
    setenv("GEMMA_CANONICAL_MODE","Gemma4-ref-M6-12core-ctx320-v2",1);unsetenv("GEMMA_LOGICAL_PREFILL_M")
    let id=try autoreleasepool {
     var x=try GemmaHead.embedding([tokens.last!],head);x=try segment.forward(x,position:f.offset);try boundary(x,"L17",step)
     for c in channels{_=try c.transmit(x,source:0,pos:posFor(f),check:check);guard let y=try c.transmit(nil,source:1,pos:posFor(f),check:check)else{throw GemmaFault.schema};x=y}
     try boundary(x,"L29",step);return try readToken(x,step)
    }
    try chunkState.complete(f);try commit(id,f)
   }
   for c in channels{try c.finish(tokens,request:req,check:check)};gsync();try withExtendedLifetime(head){try segment.reset()}
   let localMemory=Memory.snapshot(),localReset=try WarmReset(baseline:UInt64(segment.residentBaseline),active:UInt64(localMemory.activeMemory),cache:UInt64(localMemory.cacheMemory))
   var remoteRows=[[String:UInt64]]()
   for c in channels{let raw=try c.receive("WARM_RESET",pos,24,check:check),proof=try WarmReset(raw);try gneed(proof.baseline>=UInt64(manifest.packages[18..<30].reduce(0){$0+$1.payloadBytes}) && (remoteBaseline==nil || remoteBaseline==proof.baseline),.drain);remoteBaseline=proof.baseline;remoteRows.append(["baseline":proof.baseline,"active":proof.active,"cache":proof.cache]);try c.send("WARM_RESET_ACK",pos,raw,check:check)}
   try state.reset(localReset,request:req)
   let stopID=Int(tokens.last!),eos=[1,106].contains(stopID);let row:[String:Any]=["tokens":tokens,"eos":eos,"stopID":stopID,"finishReason":eos ? "text_end" : stopID==50 ? "tool_boundary":"token_cap","ttft":times.first!,"elapsed":times.last!,"decodeTokensPerSecond":times.count>1 ? Double(times.count-1)/(times.last!-times.first!):0,"diskReadsDuringTurn":(disk() ?? readBefore)-readBefore,"resident":clusterResident,"streamed":clusterStreamed];var completed=row
   completed["id"]=job.requestID;completed["sequence"]=ordinal+1;completed["epoch"]=config.epoch;completed["phase"]="TURN_COMPLETE";completed["finish"]=[1,106].contains(stopID) ? "stop":stopID==50 ? "tool_boundary":"length";completed["cache"]=0;completed["residentActive"]=localReset.active;completed["warmTurnClean"]=true;completed["strictZero"]=false;completed["remoteReset"]=remoteRows;completed["warm"]=ordinal>0;completed["coldSeconds"]=ordinal==0 ? cold:0;completed["referencePrefixChecks"]=min(tokens.count,job.referenceTokenPrefix.count)
   try gneed(!tokens.isEmpty && (config.eosIDs.contains(stopID) || tokens.count==job.maxTokens),.sequence)
   all.append(completed);try gjson(completed,work.appendingPathComponent("TURN_RESULT_\(job.requestID).json"));try gjson(["epoch":config.epoch,"phase":"TURN_COMPLETE","turns":all],work.appendingPathComponent("RESULT.json"))
  };segment.clear();head.removeAll();gsync();let m=Memory.snapshot()
  try state.clean(active:UInt64(m.activeMemory),cache:UInt64(m.cacheMemory),request:state.lastRequest)
  let end=GemmaTCPChannel.Position(request:state.lastRequest,step:-1,offset:0,count:0)
  for c in channels{_=try c.receive("CLEAN",end,0,check:check);try c.send("CLEAN_ACK",end,Data(),check:check)}
  try gneed(all.count==state.completed && state.phase == .closed)
  try gjson(["epoch":config.epoch,"phase":"SESSION_COMPLETE","turns":all,"active":0,"cache":0,"strictZero":true,"peak":m.peakMemory,"coldSeconds":cold],work.appendingPathComponent("SESSION_FINAL.json"))
 }
 static func main(){guard CommandLine.arguments.count==3 else{exit(2)};let root=URL(fileURLWithPath:CommandLine.arguments[1]),work=URL(fileURLWithPath:CommandLine.arguments[2]);Memory.cacheLimit=0;do {try run(root,work);exit(0)}catch{gsync();let m=Memory.snapshot();try? gjson(["phase":"STOP","error":String(describing:error),"active":m.activeMemory,"cache":m.cacheMemory,"peak":m.peakMemory],work.appendingPathComponent("STOP.json"));exit(1)}}
}
