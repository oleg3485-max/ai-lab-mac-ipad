import Foundation
import CryptoKit
import Darwin
import MLX

/// Incoming TCP on iPad only; Pro is the sole initiator. No native distributed group or policy changes.
/// Each frame has epoch + both authenticated PIDs + rank + sequence + shape/position + SHA + HMAC.
final class GemmaTCPChannel {
 enum Fault:Error{case identity,schema,integrity,closed,deadline;case posix(String,Int32)}
 struct Position:Equatable{let request:Int32,step:Int32,offset:Int32,count:Int32}
 struct Header:Codable,Equatable{let version:Int,epoch:String,proPID:Int32,ipadPID:Int32,source:Int,destination:Int,sequence:Int,kind:String,request:Int32,step:Int32,offset:Int32,count:Int32,payloadBytes:Int,payloadSHA:String}
 static let width=2816,vocab=262144,bytesPerToken=11264
 let rank:Int,epoch:String,proPID:Int32,ipadPID:Int32,key:SymmetricKey,fd:Int32,deadline:Double;var sentSequence=0,receivedSequence=0,bytesSent=0,bytesReceived=0,closed=false
 private let closeLock=NSLock()
 private var socketSeconds=0.0,frameSeconds=0.0,tensorSeconds=0.0,tensorSyncSeconds=0.0
 func timingSnapshot()->[Double]{[socketSeconds,frameSeconds,tensorSeconds,tensorSyncSeconds]}
 func timingDelta(_ before:[Double])->[String:Double]{let x=zip(timingSnapshot(),before).map{max(0,$0-$1)};return ["socketWaitAndIO":x[0],"frameEncodeHashDecode":x[1],"tensorSerialization":x[2],"tensorExplicitSync":x[3]]}
 init(fd:Int32,rank:Int,epoch:String,proPID:Int32,ipadPID:Int32,key:SymmetricKey,deadline:Double){self.fd=fd;self.rank=rank;self.epoch=epoch;self.proPID=proPID;self.ipadPID=ipadPID;self.key=key;self.deadline=deadline}
 deinit{close()};func close(){closeLock.lock();defer{closeLock.unlock()};if !closed{closed=true;Darwin.shutdown(fd,SHUT_RDWR);Darwin.close(fd)}}
 static func key(_ hex:String)->SymmetricKey?{guard hex.count==64,hex.allSatisfy({"0123456789abcdef".contains($0)})else{return nil};var b=Data();var i=hex.startIndex;while i<hex.endIndex{let j=hex.index(i,offsetBy:2);guard let x=UInt8(hex[i..<j],radix:16)else{return nil};b.append(x);i=j};return SymmetricKey(data:b)}
 static func sha(_ b:Data)->String{SHA256.hash(data:b).map{String(format:"%02x",$0)}.joined()}
 static func addr(_ ip:String,_ port:Int)throws->sockaddr_in{var a=sockaddr_in();a.sin_len=UInt8(MemoryLayout<sockaddr_in>.size);a.sin_family=sa_family_t(AF_INET);a.sin_port=UInt16(port).bigEndian;guard ip.hasPrefix("169.254."),inet_pton(AF_INET,ip,&a.sin_addr)==1 else{throw Fault.identity};return a}
 static func endpoint(_ fd:Int32,_ peer:Bool)throws->String{var a=sockaddr_in();var l=socklen_t(MemoryLayout<sockaddr_in>.size);let r=withUnsafeMutablePointer(to:&a){$0.withMemoryRebound(to:sockaddr.self,capacity:1){peer ? getpeername(fd,$0,&l):getsockname(fd,$0,&l)}};guard r==0 else{throw Fault.posix("endpoint",errno)};var b=[CChar](repeating:0,count:Int(INET_ADDRSTRLEN));guard inet_ntop(AF_INET,&a.sin_addr,&b,socklen_t(b.count)) != nil else{throw Fault.posix("inet_ntop",errno)};return String(cString:b)}
 static func wait(_ fd:Int32,_ ev:Int16,_ end:Double,_ check:()throws->Void)throws{while true{try check();guard Date().timeIntervalSince1970<end else{throw Fault.deadline};var p=pollfd(fd:fd,events:ev,revents:0);let r=poll(&p,1,100);if r>0{return};if r<0 && errno != EINTR{throw Fault.posix("poll",errno)}}}
 static func configure(_ fd:Int32)throws{var one:Int32=1;guard fcntl(fd,F_SETFL,O_NONBLOCK)==0,setsockopt(fd,SOL_SOCKET,SO_NOSIGPIPE,&one,socklen_t(MemoryLayout<Int32>.size))==0 else{throw Fault.posix("configure",errno)};guard setsockopt(fd,IPPROTO_TCP,TCP_NODELAY,&one,socklen_t(MemoryLayout<Int32>.size))==0 else{throw Fault.posix("TCP_NODELAY",errno)}}
 static func bound(_ own:String,_ iface:String,_ port:Int)throws->Int32{let fd=socket(AF_INET,SOCK_STREAM,IPPROTO_TCP);guard fd>=0 else{throw Fault.posix("socket",errno)};do{try configure(fd);if port != 0 {
    var one: Int32 = 1
    if setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size)) == -1 {
        throw Fault.posix("SO_REUSEADDR", errno)
    }
};var idx=if_nametoindex(iface);guard idx>0,setsockopt(fd,IPPROTO_IP,IP_BOUND_IF,&idx,socklen_t(MemoryLayout<UInt32>.size))==0 else{throw Fault.posix("IP_BOUND_IF",errno)};var a=try addr(own,port);guard withUnsafePointer(to:&a,{$0.withMemoryRebound(to:sockaddr.self,capacity:1){Darwin.bind(fd,$0,socklen_t(MemoryLayout<sockaddr_in>.size))}})==0 else{throw Fault.posix("bind",errno)};return fd}catch{Darwin.close(fd);throw error}}
 static func open(rank:Int,own:String,peer:String,iface:String,port:Int,epoch:String,proPID:Int32,ipadPID:Int32,key:SymmetricKey,deadline:Double,listenerReady:()throws->Void,waitReady:()throws->Void,check:()throws->Void)throws->GemmaTCPChannel{
  guard [0,1].contains(rank),own != peer,54400...54403 ~= port else{throw Fault.identity};
#if os(iOS)
  guard rank==1 else{throw Fault.identity}
#else
  guard rank==0 else{throw Fault.identity}
#endif
  try check();let tcp:Int32
  if rank==1{
   // iPad never calls connect. Exact en3 bind -> listen -> one accept only, then listener closes.
   let listener=try bound(own,iface,port);defer{Darwin.close(listener)};guard listen(listener,1)==0 else{throw Fault.posix("iPad listen",errno)};try listenerReady();try wait(listener,Int16(POLLIN),min(deadline,Date().timeIntervalSince1970+90),check);tcp=Darwin.accept(listener,nil,nil);guard tcp>=0 else{throw Fault.posix("iPad accept",errno)}
  }else{
#if os(macOS)
   try waitReady();let fd=try bound(own,iface,0);do{var a=try addr(peer,port);let r=withUnsafePointer(to:&a){$0.withMemoryRebound(to:sockaddr.self,capacity:1){Darwin.connect(fd,$0,socklen_t(MemoryLayout<sockaddr_in>.size))}};if r != 0{let e=errno;guard e==EINPROGRESS else{throw Fault.posix("Pro connect",e)};try wait(fd,Int16(POLLOUT),min(deadline,Date().timeIntervalSince1970+10),check);var so:Int32=0;var l=socklen_t(MemoryLayout<Int32>.size);guard getsockopt(fd,SOL_SOCKET,SO_ERROR,&so,&l)==0 else{throw Fault.posix("Pro getsockopt",errno)};guard so==0 else{throw Fault.posix("Pro SO_ERROR",so)}};tcp=fd}catch{Darwin.close(fd);throw error}
#else
   throw Fault.identity // iPad binary has no outgoing connect branch.
#endif
  }
  do{try configure(tcp);guard try endpoint(tcp,false)==own,try endpoint(tcp,true)==peer else{throw Fault.identity}}catch{Darwin.close(tcp);throw error}
  let c=GemmaTCPChannel(fd:tcp,rank:rank,epoch:epoch,proPID:proPID,ipadPID:ipadPID,key:key,deadline:deadline)
  do{try c.handshake(check:check);return c}catch{c.close();throw error}
 }
 func write(_ d:Data,_ check:()throws->Void)throws{let t=ProcessInfo.processInfo.systemUptime;defer{socketSeconds+=ProcessInfo.processInfo.systemUptime-t};guard !closed else{throw Fault.closed};var off=0;while off<d.count{try Self.wait(fd,Int16(POLLOUT),deadline,check);let n=d.withUnsafeBytes{Darwin.send(fd,$0.baseAddress!.advanced(by:off),d.count-off,0)};if n>0{off+=n;bytesSent+=n}else if n==0{throw Fault.closed}else if errno != EAGAIN && errno != EWOULDBLOCK && errno != EINTR{throw Fault.posix("send",errno)}}}
 func read(_ n:Int,_ check:()throws->Void)throws->Data{let t=ProcessInfo.processInfo.systemUptime;defer{socketSeconds+=ProcessInfo.processInfo.systemUptime-t};guard !closed,n>=0,n<=193*Self.bytesPerToken+4096 else{throw Fault.schema};if n==0{return Data()};var d=Data(count:n),off=0;while off<n{try Self.wait(fd,Int16(POLLIN),deadline,check);let r=d.withUnsafeMutableBytes{(p:UnsafeMutableRawBufferPointer)in Darwin.recv(fd,p.baseAddress!.advanced(by:off),n-off,0)};if r>0{off+=r;bytesReceived+=r}else if r==0{throw Fault.closed}else if errno != EAGAIN && errno != EWOULDBLOCK && errno != EINTR{throw Fault.posix("recv",errno)}};return d}
 func header(_ kind:String,_ pos:Position,_ payload:Data,_ source:Int,_ sequence:Int)throws->Header{
  guard [0,1].contains(source),sequence>=0,sequence<8192,payload.count<=193*Self.bytesPerToken else{throw Fault.schema}
  if ["PROBE_FP32","PROBE_ECHO"].contains(kind){guard pos.request==1,(0..<100).contains(pos.step),pos.offset==0,pos.count==(pos.step%2==0 ? 1:14),payload.count==Int(pos.count)*Self.bytesPerToken,(kind=="PROBE_FP32" ? source==0:source==1)else{throw Fault.schema}}
  else if ["HEARTBEAT","HEARTBEAT_ACK"].contains(kind){guard pos.request==0,(0..<4096).contains(pos.step),pos.offset==0,pos.count==0,payload.count==0,(kind=="HEARTBEAT" ? source==0:source==1) else{throw Fault.schema}}
  else if ["PROBE_PASS","PROBE_PASS_ACK"].contains(kind){guard pos.request==1,pos.step==100,pos.offset==0,pos.count==0,payload.count==12,(kind=="PROBE_PASS" ? source==0:source==1)else{throw Fault.schema}}
  else if ["WARM_TURN","WARM_TURN_ACK","WARM_RESET","WARM_RESET_ACK"].contains(kind) {
   let turn=kind=="WARM_TURN" || kind=="WARM_TURN_ACK",fromPro=kind=="WARM_TURN" || kind=="WARM_RESET_ACK"
   guard (2...5).contains(pos.request),pos.step == -1,pos.offset==0,pos.count==0,payload.count==(turn ? 8:24),source==(fromPro ? 0:1) else {throw Fault.schema}
  }
  else{guard ["HELLO","HELLO_ACK","FP32","DECISION","DECISION_ACK","END","END_ACK","RESIDENT","READY_ACK","NEW_TURN","NEW_TURN_ACK","CLEAN","CLEAN_ACK"].contains(kind),((pos.request==0 && ["HELLO","HELLO_ACK"].contains(kind) && pos.step == -1 && pos.offset==0 && pos.count==0) || ((2...5).contains(pos.request) && !["HELLO","HELLO_ACK"].contains(kind) && pos.step >= -1 && pos.step<=1031 && pos.offset>=0 && pos.count>=0 && pos.count<=193 && Int(pos.offset)+Int(pos.count)<=GemmaMath.cap)) else{throw Fault.schema}}
  return Header(version:1,epoch:epoch,proPID:proPID,ipadPID:ipadPID,source:source,destination:1-source,sequence:sequence,kind:kind,request:pos.request,step:pos.step,offset:pos.offset,count:pos.count,payloadBytes:payload.count,payloadSHA:Self.sha(payload))
 }
 func send(_ kind:String,_ pos:Position,_ payload:Data,check:()throws->Void)throws{let t=ProcessInfo.processInfo.systemUptime,io=socketSeconds;defer{frameSeconds+=max(0,ProcessInfo.processInfo.systemUptime-t-(socketSeconds-io))};let h=try header(kind,pos,payload,rank,sentSequence),enc=JSONEncoder();enc.outputFormatting=[.sortedKeys];let raw=try enc.encode(h);guard raw.count<4096 else{throw Fault.schema};var n=UInt32(raw.count).bigEndian,macData=raw;macData.append(payload);let mac=Data(HMAC<SHA256>.authenticationCode(for:macData,using:key));try write(Data(bytes:&n,count:4),check);try write(raw,check);try write(payload,check);try write(mac,check);sentSequence+=1}
 func receive(_ kind:String,_ pos:Position,_ expectedBytes:Int,check:()throws->Void)throws->Data{let t=ProcessInfo.processInfo.systemUptime,io=socketSeconds;defer{frameSeconds+=max(0,ProcessInfo.processInfo.systemUptime-t-(socketSeconds-io))};let n=try read(4,check).withUnsafeBytes{$0.loadUnaligned(as:UInt32.self).bigEndian};guard n>0,n<4096 else{throw Fault.schema};let raw=try read(Int(n),check),h=try JSONDecoder().decode(Header.self,from:raw);guard h.payloadBytes==expectedBytes,expectedBytes>=0,expectedBytes<=GemmaMath.cap*Self.bytesPerToken else{throw Fault.schema};let payload=try read(expectedBytes,check),mac=try read(32,check);var data=raw;data.append(payload);let expect=try header(kind,pos,payload,1-rank,receivedSequence);guard h==expect,HMAC<SHA256>.isValidAuthenticationCode(mac,authenticating:data,using:key)else{throw Fault.integrity};receivedSequence+=1;return payload}
 func handshake(check:()throws->Void)throws{let p=Position(request:0,step:-1,offset:0,count:0);if rank==0{try send("HELLO",p,Data(),check:check);_=try receive("HELLO_ACK",p,0,check:check)}else{_=try receive("HELLO",p,0,check:check);try send("HELLO_ACK",p,Data(),check:check)}}
 static func probePayload(_ step:Int,_ count:Int)->Data{let v=(0..<count*width).map{Float((($0+step*17)%4096)-2048)/1024};return v.withUnsafeBytes{Data($0)}}
 static func percentile(_ rows:[Double],_ p:Double)->Double{let sorted=rows.sorted();return sorted[max(0,min(sorted.count-1,Int(ceil(p*Double(sorted.count)))-1))]}
 // First authenticated session gate, before any model tensor allocation. 50 of each FP32 size, both directions.
 func probe100(check:()throws->Void,audit:(String,[String:Any])throws->Void)throws{
  guard sentSequence==1,receivedSequence==1 else{throw Fault.identity};let begin=ProcessInfo.processInfo.systemUptime,send0=bytesSent,recv0=bytesReceived;var bySize=[Int:[Double]](),totalPayload=0
  func gate()throws{try check();guard ProcessInfo.processInfo.systemUptime-begin<30 else{throw Fault.deadline}}
  for i in 0..<100{try gate();let count=i%2==0 ? 1:14,pos=Position(request:1,step:Int32(i),offset:0,count:Int32(count)),payload=Self.probePayload(i,count),n=count*Self.bytesPerToken,t=ProcessInfo.processInfo.systemUptime
   guard payload.count==n else{throw Fault.schema}
   if rank==0{try send("PROBE_FP32",pos,payload,check:gate);let echo=try receive("PROBE_ECHO",pos,n,check:gate);guard echo==payload else{throw Fault.integrity}}
   else{let x=try receive("PROBE_FP32",pos,n,check:gate);guard x==payload else{throw Fault.integrity};try send("PROBE_ECHO",pos,x,check:gate)}
   let dt=ProcessInfo.processInfo.systemUptime-t;try gate();bySize[n,default:[]].append(dt);totalPayload+=n;try audit("transport_probe",["round":i,"count":count,"payloadBytes":n,"sha256":Self.sha(payload),"seconds":dt,"verified":true,"role":rank==0 ? "initiator_RTT":"echo_service_including_wait"])
  }
  guard sentSequence==101,receivedSequence==101,totalPayload==8_448_000,bySize[11264]?.count==50,bySize[157696]?.count==50 else{throw Fault.integrity}
  let barrier=Position(request:1,step:100,offset:0,count:0),proof=[Int32(100),50,50].withUnsafeBytes{Data($0)};if rank==0{try send("PROBE_PASS",barrier,proof,check:gate);let a=try receive("PROBE_PASS_ACK",barrier,proof.count,check:gate);guard a==proof else{throw Fault.integrity}}else{let a=try receive("PROBE_PASS",barrier,proof.count,check:gate);guard a==proof else{throw Fault.integrity};try send("PROBE_PASS_ACK",barrier,proof,check:gate)};guard sentSequence==102,receivedSequence==102 else{throw Fault.integrity};try audit("transport_probe_barrier",["status":"BOTH_VERIFIED_100","sentSequence":sentSequence,"receivedSequence":receivedSequence]);
  let summaries=bySize.keys.sorted().map{n -> [String:Any] in let x=bySize[n]!;return ["payloadBytes":n,"rounds":x.count,"p50Seconds":Self.percentile(x,0.5),"p95Seconds":Self.percentile(x,0.95),"maxSeconds":x.max()!]};try audit("transport_probe_summary",["status":"PASS_100_BIDIRECTIONAL_FP32_BEFORE_MODEL","rounds":100,"payloadSent":totalPayload,"payloadReceived":totalPayload,"wireSent":bytesSent-send0,"wireReceived":bytesReceived-recv0,"elapsedSeconds":ProcessInfo.processInfo.systemUptime-begin,"sizeSummaries":summaries,"role":rank==0 ? "initiator_RTT":"echo_service_including_wait"])
 }
 func transmit(_ x:MLXArray?,source:Int,pos:Position,check:()throws->Void)throws->MLXArray?{guard source==0 || source==1,pos.count>0 && pos.count<=193 else{throw Fault.identity};let bytes=Int(pos.count)*Self.bytesPerToken;if rank==source{guard let x,x.dtype == .bfloat16,x.shape==[1,Int(pos.count),Self.width]else{throw Fault.schema};let sy=ProcessInfo.processInfo.systemUptime;eval(x);MLX.Stream.cpu.synchronize();MLX.Stream.gpu.synchronize();tensorSyncSeconds+=ProcessInfo.processInfo.systemUptime-sy;let t=ProcessInfo.processInfo.systemUptime;let v=x.asType(.float32).asArray(Float.self);guard v.count*4==bytes,v.allSatisfy({$0.isFinite})else{throw Fault.schema};let b=v.withUnsafeBytes{Data($0)};tensorSeconds+=ProcessInfo.processInfo.systemUptime-t;try send("FP32",pos,b,check:check);return nil}else{guard x==nil else{throw Fault.identity};let b=try receive("FP32",pos,bytes,check:check);let t=ProcessInfo.processInfo.systemUptime,a=MLXArray(b,[1,Int(pos.count),Self.width],dtype:.float32);tensorSeconds+=ProcessInfo.processInfo.systemUptime-t;let sy=ProcessInfo.processInfo.systemUptime;eval(a);MLX.Stream.cpu.synchronize();tensorSyncSeconds+=ProcessInfo.processInfo.systemUptime-sy;let readback=ProcessInfo.processInfo.systemUptime;let v=a.asArray(Float.self);guard v.allSatisfy({$0.isFinite}),v.withUnsafeBytes({Data($0)})==b else{throw Fault.integrity};tensorSeconds+=ProcessInfo.processInfo.systemUptime-readback;let z=a.asType(.bfloat16);eval(z);guard z.asType(.float32).asArray(Float.self)==v else{throw Fault.integrity};return z}}
 func decision(_ id:Int?,pos:Position,stop:Bool,check:()throws->Void)throws->[Int32]{let b:Data,d:[Int32];if rank==0{guard let id,(0..<Self.vocab).contains(id)else{throw Fault.schema};d=[pos.request,pos.step,pos.offset+pos.count,Int32(id),stop ? 1:0];b=d.withUnsafeBytes{Data($0)};try send("DECISION",pos,b,check:check);let ack=try receive("DECISION_ACK",pos,b.count,check:check);guard ack==b else{throw Fault.integrity}}else{guard id==nil else{throw Fault.identity};b=try receive("DECISION",pos,20,check:check);d=b.withUnsafeBytes{Array($0.bindMemory(to:Int32.self))};guard d.count==5,d[0]==pos.request,d[1]==pos.step,d[2]==pos.offset+pos.count,d[3]>=0,d[3]<Self.vocab,(0...1).contains(d[4])else{throw Fault.schema};try send("DECISION_ACK",pos,b,check:check)};return d}
 func finish(_ tokens:[Int32],request:Int32=0,check:()throws->Void)throws{guard !tokens.isEmpty,tokens.count<=1024 else{throw Fault.schema};let p=Position(request:request,step:-1,offset:0,count:0),b=tokens.withUnsafeBytes{Data($0)};if rank==0{try send("END",p,b,check:check);let ack=try receive("END_ACK",p,b.count,check:check);guard ack==b else{throw Fault.integrity}}else{let x=try receive("END",p,b.count,check:check);guard x==b else{throw Fault.integrity};try send("END_ACK",p,b,check:check)}}
}
