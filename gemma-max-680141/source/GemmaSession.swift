import Foundation
import CryptoKit
import Darwin
import Metal
import MLX
#if os(iOS)
import UIKit
#endif




enum ChunkProtocolError: Error { case invalid, sequence, overflow }
struct ChunkFrame: Equatable {
    enum Kind: Equatable { case prefill, decode }
    let kind: Kind
    let step: Int
    let offset: Int
    let count: Int
    let finalPrefill: Bool
    var wireBytes: Int { count * 11264 }
}
struct ChunkedPrefillState {
    enum Phase: Equatable { case prefill, awaitingDecision, decode, finished }
    static let contextCap = 2048, chunkCap = 193, outputCap = 1024
    let inputCount: Int, maxTokens: Int
    private(set) var phase: Phase = .prefill
    private(set) var offset = 0
    private(set) var step = 0
    private(set) var generated = 0
    private(set) var lastFrame: ChunkFrame?
    init(inputCount: Int, maxTokens: Int) throws {
        guard inputCount >= 1, inputCount <= 1537, maxTokens >= 1, maxTokens <= Self.outputCap,
              inputCount + maxTokens - 1 <= Self.contextCap else { throw ChunkProtocolError.overflow }
        self.inputCount = inputCount; self.maxTokens = maxTokens
    }
    func next() throws -> ChunkFrame {
        switch phase {
        case .prefill:
            let k=(inputCount+Self.chunkCap-1)/Self.chunkCap;let n=inputCount/k+(step<inputCount%k ? 1:0)
            guard n > 0, step < k, offset+n <= inputCount else { throw ChunkProtocolError.sequence }
            return ChunkFrame(kind:.prefill,step:step,offset:offset,count:n,finalPrefill:offset+n==inputCount)
        case .decode:
            guard offset >= inputCount, offset < Self.contextCap, generated > 0, generated < maxTokens, step <= 1031 else { throw ChunkProtocolError.sequence }
            return ChunkFrame(kind:.decode,step:step,offset:offset,count:1,finalPrefill:false)
        default: throw ChunkProtocolError.sequence
        }
    }
    mutating func complete(_ frame: ChunkFrame) throws {
        guard try next() == frame, frame.count <= Self.chunkCap, frame.offset+frame.count <= Self.contextCap,
              frame.wireBytes <= Self.chunkCap*11264 else { throw ChunkProtocolError.sequence }
        offset += frame.count; step += 1; lastFrame = frame
        if frame.kind == .decode || frame.finalPrefill { phase = .awaitingDecision }
    }
    mutating func decision(token: Int, stop: Bool, frame: ChunkFrame) throws {
        guard phase == .awaitingDecision, frame == lastFrame, (0..<262144).contains(token), generated < maxTokens else { throw ChunkProtocolError.sequence }
        let terminal = [1,106,50].contains(token) || generated+1 == maxTokens
        guard terminal == stop else { throw ChunkProtocolError.sequence }
        generated += 1
        phase = terminal ? .finished : .decode
    }
}

extension ChunkedPrefillState {
    func prefillFrames() throws -> [ChunkFrame] {
        guard phase == .prefill && offset == 0 && step == 0 else{throw ChunkProtocolError.sequence}
        var copy=self, frames=[ChunkFrame]()
        while copy.phase == .prefill {let f=try copy.next();frames.append(f);try copy.complete(f)}
        guard frames.count<=8,frames.last?.finalPrefill==true,copy.offset==inputCount else{throw ChunkProtocolError.sequence}
        return frames
    }
}

enum WarmProtocolError: Error { case schema, sequence, timeout, reset }
struct WarmTurn: Equatable {
    let count: Int
    let cap: Int
    var closing: Bool { count == 0 && cap == 0 }
    init(count: Int, cap: Int) throws {
        guard (count == 0 && cap == 0) || (count >= 1 && count <= 1537 && cap >= 1 && cap <= 1024 && count + cap - 1 <= 2048) else { throw WarmProtocolError.schema }
        self.count = count; self.cap = cap
    }
    init(_ payload: Data) throws {
        guard payload.count == 8 else { throw WarmProtocolError.schema }
        try self.init(count: Int(payload.prefix(4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self).bigEndian }),
                      cap: Int(payload.suffix(4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self).bigEndian }))
    }
    var payload: Data {
        [UInt32(count).bigEndian, UInt32(cap).bigEndian].withUnsafeBytes { Data($0) }
    }
}
struct WarmReset: Equatable {
    let baseline: UInt64
    let active: UInt64
    let cache: UInt64
    init(baseline: UInt64, active: UInt64, cache: UInt64) throws {
        guard baseline > 0, active == baseline, cache == 0 else { throw WarmProtocolError.reset }
        self.baseline = baseline; self.active = active; self.cache = cache
    }
    init(_ payload: Data) throws {
        guard payload.count == 24 else { throw WarmProtocolError.schema }
        let v = (0..<3).map { i in payload.subdata(in: 8*i..<8*(i+1)).withUnsafeBytes { $0.loadUnaligned(as: UInt64.self).bigEndian } }
        try self.init(baseline: v[0], active: v[1], cache: v[2])
    }
    var payload: Data { [baseline.bigEndian, active.bigEndian, cache.bigEndian].withUnsafeBytes { Data($0) } }
}
struct WarmTurnState {
    enum Phase: Equatable { case waiting, running, closing, closed }
    let first: WarmTurn
    let maxTurns: Int
    private(set) var completed = 0
    private(set) var phase: Phase = .waiting
    private(set) var baseline: UInt64?
    init(first: WarmTurn, maxTurns: Int) throws {
        guard !first.closing, (2...4).contains(maxTurns) else { throw WarmProtocolError.schema }
        self.first = first; self.maxTurns = maxTurns
    }
    var nextRequest: Int32 { Int32(2 + completed) }
    var lastRequest: Int32 { Int32(1 + completed) }
    mutating func command(_ turn: WarmTurn, request: Int32) throws {
        guard phase == .waiting, completed < maxTurns, request == nextRequest else { throw WarmProtocolError.sequence }
        if turn.closing {
            guard completed > 0 else { throw WarmProtocolError.sequence }
            phase = .closing
        } else {
            if completed == 0, turn != first { throw WarmProtocolError.sequence }
            phase = .running
        }
    }
    mutating func reset(_ proof: WarmReset, request: Int32) throws {
        guard phase == .running, request == nextRequest, baseline == nil || baseline == proof.baseline else { throw WarmProtocolError.sequence }
        baseline = proof.baseline
        completed += 1
        phase = completed == maxTurns ? .closing : .waiting
    }
    mutating func clean(active: UInt64, cache: UInt64, request: Int32) throws {
        guard phase == .closing, completed > 0, request == lastRequest, active == 0, cache == 0 else { throw WarmProtocolError.reset }
        phase = .closed
    }
}

struct GemmaGrant:Codable {
 let warmMaxTurns:Int?
 let version:Int,epoch:String,model:String,manifestSHA:String,keyHex:String,role:String,workerPID:Int32,proPID:Int32,proIP:String,proInterface:String,workerIP:String,workerInterface:String,controlPort:Int,dataPort:Int,layout:[Int],layerStart:Int,layerEnd:Int,promptCounts:[Int],maxTokens:Int,contextCap:Int,eosIDs:[Int],issued:Double,expires:Double,coldRequiredBytes:UInt64
 func validate(_ pid:Int32,worker:Bool)throws {let now=Date().timeIntervalSince1970;try gneed(version==3 && UUID(uuidString:epoch)?.uuidString.lowercased()==epoch && model=="Gemma-4-26B-A4B-it-MLX-4bit" && manifestSHA==GemmaManifest.pin && GemmaTCPChannel.key(keyHex) != nil && workerPID>0 && proPID>0 && pid==(worker ? workerPID:proPID) && [2,3].contains(layout.count) && layout.reduce(0,+)==30 && layout.allSatisfy{$0>0} && ["ipad","phone"].contains(role),.identity)
  // Role-specific contiguous layout and ports; no Air, arbitrary route, or layer gaps.
  let rank=(role=="ipad" ? 1:2);try gneed(["ipad","phone"].contains(role) && rank<layout.count && layerStart==layout.prefix(rank).reduce(0,+) && layerEnd==layerStart+layout[rank] && layerEnd<=30 && controlPort==(role=="ipad" ? 54400:54402) && dataPort==controlPort+1 && proIP.hasPrefix("169.254.") && workerIP.hasPrefix("169.254.") && proIP != workerIP && proInterface.hasPrefix("en") && workerInterface.hasPrefix("en") && contextCap==2048 && (1...1024).contains(maxTokens) && (1...4).contains(promptCounts.count) && promptCounts.allSatisfy{1<=$0 && $0<=1537 && $0+maxTokens-1<=contextCap} && !eosIDs.isEmpty && eosIDs.allSatisfy{(0..<262144).contains($0)} && issued<=now && now<expires && expires-issued<=900 && coldRequiredBytes>2*GiB,.identity)
  try gneed(version==3 && (2...4).contains(warmMaxTurns ?? 0) && layout==[18,12] && role=="ipad" && promptCounts.count==1,.identity)
 }
 func key(_ domain:String,raw:Data)throws->SymmetricKey {guard let seed=GemmaTCPChannel.key(keyHex) else{throw GemmaFault.identity};return SymmetricKey(data:Data(HMAC<SHA256>.authenticationCode(for:Data(("AI_LAB_GEMMA_V1:"+domain+":"+gsha(raw)).utf8),using:seed)))}
}
final class GemmaLease {
 private let lock=NSLock();private var stamp=0.0,failed=false,stopped=false
 func touch(){lock.lock();stamp=ProcessInfo.processInfo.systemUptime;lock.unlock()}
 func stop(_ fault:Bool){lock.lock();stopped=true;failed=failed || fault;lock.unlock()}
 func done()->Bool{lock.lock();defer{lock.unlock()};return stopped}
 func check()throws{lock.lock();let age=ProcessInfo.processInfo.systemUptime-stamp,ok=(!failed && !stopped && age>=0 && age<2);lock.unlock();try gneed(ok,.unsafe("heartbeat stale or fault"))}
 func healthy()throws{lock.lock();let f=failed;lock.unlock();try gneed(!f,.unsafe("heartbeat failure"))}
}
func gchannel(_ g:GemmaGrant,raw:Data,rank:Int,control:Bool,ready:()throws->Void,waitReady:()throws->Void,check:()throws->Void)throws->GemmaTCPChannel{try GemmaTCPChannel.open(rank:rank,own:rank==0 ? g.proIP:g.workerIP,peer:rank==0 ? g.workerIP:g.proIP,iface:rank==0 ? g.proInterface:g.workerInterface,port:control ? g.controlPort:g.dataPort,epoch:g.epoch,proPID:g.proPID,ipadPID:g.workerPID,key:g.key(control ? "control":"data",raw:raw),deadline:g.expires,listenerReady:ready,waitReady:waitReady,check:check)}
func gheartbeat(_ ch:GemmaTCPChannel,lease:GemmaLease,baseCheck:@escaping()throws->Void){lease.touch();DispatchQueue.global(qos:.userInitiated).async{do{var i:Int32=0;lease.touch();while !lease.done(){try baseCheck();let p=GemmaTCPChannel.Position(request:0,step:i,offset:0,count:0);let t=ProcessInfo.processInfo.systemUptime;func check()throws{try baseCheck();try gneed(ProcessInfo.processInfo.systemUptime-t<2,.expired)};if ch.rank==0{try ch.send("HEARTBEAT",p,Data(),check:check);_=try ch.receive("HEARTBEAT_ACK",p,0,check:check)}else{_=try ch.receive("HEARTBEAT",p,0,check:check);try ch.send("HEARTBEAT_ACK",p,Data(),check:check)};lease.touch();i+=1;if ch.rank==0{Thread.sleep(forTimeInterval:0.25)}}}catch{lease.stop(true)};ch.close()}}
func gaudit(_ path:URL,_ kind:String,_ fields:[String:Any])throws {var x=fields;x["event"]=kind;x["time"]=Date().timeIntervalSince1970;x["monotonic"]=ProcessInfo.processInfo.systemUptime;var d=try JSONSerialization.data(withJSONObject:x,options:[.sortedKeys]);d.append(10);if !FileManager.default.fileExists(atPath:path.path){try d.write(to:path,options:.atomic)}else{let h=try FileHandle(forWritingTo:path);try h.seekToEnd();try h.write(contentsOf:d);try h.close()}}
#if os(iOS)
final class GemmaMobileHealth {
 private let lock=NSLock();private var active=false,charging=false,lowPower=false,warning=0,stamp=0.0
 func update(_ foreground:Bool){lock.lock();defer{lock.unlock()};active=foreground;charging=[.charging,.full].contains(UIDevice.current.batteryState);lowPower=ProcessInfo.processInfo.isLowPowerModeEnabled;stamp=ProcessInfo.processInfo.systemUptime}
 func warn(){lock.lock();warning+=1;lock.unlock()}
 func sample()->(Bool,Bool,Bool,Int,Double){lock.lock();defer{lock.unlock()};return(active,charging,lowPower,warning,ProcessInfo.processInfo.systemUptime-stamp)}
 func check()throws {let (a,c,l,w,age)=sample();try gneed(a && c && !l && w==0 && age>=0 && age<2 && ProcessInfo.processInfo.thermalState == .nominal,.unsafe("mobile health"))}
}
final class GemmaMobileGuard {
 let health:GemmaMobileHealth,device:MTLDevice,grant:GemmaGrant,lease:GemmaLease,deadline:Double
 init(_ h:GemmaMobileHealth,_ g:GemmaGrant,_ l:GemmaLease)throws {guard let d=MTLCreateSystemDefaultDevice()else{throw GemmaFault.unsafe("Metal missing")};health=h;device=d;grant=g;lease=l;deadline=ProcessInfo.processInfo.systemUptime+max(0,g.expires-Date().timeIntervalSince1970)}
 func base()throws{try health.check();try gneed(ProcessInfo.processInfo.systemUptime<deadline && Date().timeIntervalSince1970<grant.expires,.expired)}
 func check(_ stage:String,_ next:UInt64)throws {try base();try lease.check();let available=UInt64(os_proc_available_memory()),physical=ProcessInfo.processInfo.physicalMemory,cap=UInt64(device.recommendedMaxWorkingSetSize)*8/10,metal=UInt64(device.currentAllocatedSize),floor=2*GiB+64*1024*1024;guard let footprint=gfootprint(),physical>2*GiB,footprint<=physical-2*GiB,available>=floor,metal<=cap,next<=available-floor,next<=physical-2*GiB-footprint,next<=cap-metal else{throw GemmaFault.unsafe("\(stage): avail=\(available) physical=\(physical) footprint=\(gfootprint() ?? 0) metal=\(metal) cap=\(cap) next=\(next)")}}
 func telemetry()->[String:Any]{let (a,c,l,w,age)=health.sample();let m=Memory.snapshot();return ["active":m.activeMemory,"cache":m.cacheMemory,"peak":m.peakMemory,"available":UInt64(os_proc_available_memory()),"physical":ProcessInfo.processInfo.physicalMemory,"footprint":gfootprint() ?? 0,"metalRecommended":device.recommendedMaxWorkingSetSize,"metalAllocated":device.currentAllocatedSize,"foreground":a,"charging":c,"lowPower":l,"warnings":w,"healthAge":age,"thermal":ProcessInfo.processInfo.thermalState.rawValue,"pid":getpid()]}
}
func gworker(_ g:GemmaGrant,raw:Data,root:URL,health:GemmaMobileHealth,auditPath:URL,status:URL)throws {
 try g.validate(getpid(),worker:true);let lease=GemmaLease(),guarder=try GemmaMobileGuard(health,g,lease);let control=try gchannel(g,raw:raw,rank:1,control:true,ready:{try gjson(["epoch":g.epoch,"phase":"CONTROL_LISTENER","pid":getpid()],status)},waitReady:{},check:guarder.base);gheartbeat(control,lease:lease,baseCheck:guarder.base);defer{lease.stop(false)}
 func check()throws{try guarder.check("transport",0)};let data=try gchannel(g,raw:raw,rank:1,control:false,ready:{try gjson(["epoch":g.epoch,"phase":"DATA_LISTENER","pid":getpid()],status)},waitReady:{},check:check);defer{data.close()}
 try data.probe100(check:check,audit:{k,v in try gaudit(auditPath,k,v)});let manifest=try GemmaManifest.read(root);let weights=manifest.packages[g.layerStart..<g.layerEnd].reduce(0){$0+$1.payloadBytes};let prospective=UInt64(weights)+(g.layerStart..<g.layerEnd).reduce(UInt64(0)){$0+gkv($1)}+GiB;try gneed(g.coldRequiredBytes>=prospective+2*GiB+64*1024*1024,.unsafe("understated resource plan"));for _ in 0..<4{try guarder.check("cold admission",prospective);Thread.sleep(forTimeInterval:0.2)}
 var currentRequest:Int32=0;let segment=try GemmaResidentSegment(Array(g.layerStart..<g.layerEnd),root:root,manifest:manifest,check:guarder.check,audit:{k,v in try gaudit(auditPath,k,g.version==3 ? v.merging(["request":currentRequest],uniquingKeysWith:{_,b in b}):v)});defer{segment.clear()};try segment.load();let p=GemmaTCPChannel.Position(request:2,step:-1,offset:0,count:0);let receipt=try JSONSerialization.data(withJSONObject:guarder.telemetry().merging(["resident":segment.resident],uniquingKeysWith:{$1}),options:[.sortedKeys]);let summary=[Int32(segment.resident)].withUnsafeBytes{Data($0)};try gaudit(auditPath,"fully_resident",["resident":segment.resident,"status":String(decoding:receipt,as:UTF8.self)]);try data.send("RESIDENT",p,summary,check:check);_=try data.receive("READY_ACK",p,0,check:check)
 if g.version==3 {
  var state=try WarmTurnState(first:WarmTurn(count:g.promptCounts[0],cap:g.maxTokens),maxTurns:g.warmMaxTurns!)
  while state.phase == .waiting {
   try check();let request=state.nextRequest,pos=GemmaTCPChannel.Position(request:request,step:-1,offset:0,count:0)
   let idleEnd=ProcessInfo.processInfo.systemUptime+35
   func idleGate()throws{try check();try gneed(ProcessInfo.processInfo.systemUptime<idleEnd,.expired)}
   let payload=try data.receive("WARM_TURN",pos,8,check:idleGate),turn=try WarmTurn(payload)
   try state.command(turn,request:request);try data.send("WARM_TURN_ACK",pos,payload,check:check)
   if turn.closing{break}
   currentRequest=request
   // A separate bounded route file per turn prevents a long earlier response hiding new prefill diagnostics.
   let routeFile=root.deletingLastPathComponent().appendingPathComponent("CANONICAL_ROUTE_\(g.epoch)_TURN_\(request).log")
   try gneed(!FileManager.default.fileExists(atPath:routeFile.path),.identity);setenv("GEMMA_CANONICAL_LOG",routeFile.path,1)
   defer{setenv("GEMMA_CANONICAL_LOG",root.deletingLastPathComponent().appendingPathComponent("CANONICAL_ROUTE_680109.log").path,1)}
   try gneed(segment.position==0,.sequence)
   var chunkState=try ChunkedPrefillState(inputCount:turn.count,maxTokens:turn.cap),tokens=[Int32]()
   let split=turn.count>ChunkedPrefillState.chunkCap
   if split {setenv("GEMMA_CANONICAL_MODE","Gemma4-ref-M6-unchunked-2048-v5",1);setenv("GEMMA_LOGICAL_PREFILL_M",String(turn.count),1)}
   else {setenv("GEMMA_CANONICAL_MODE","Gemma4-ref-M6-12core-ctx320-v2",1);unsetenv("GEMMA_LOGICAL_PREFILL_M")}
   defer {setenv("GEMMA_CANONICAL_MODE","Gemma4-ref-M6-12core-ctx320-v2",1);unsetenv("GEMMA_LOGICAL_PREFILL_M")}
   // Transport-only segmentation: receive and authenticate all rows before full logical compute.
   let frames=try chunkState.prefillFrames()
   func posFor(_ f:ChunkFrame)->GemmaTCPChannel.Position{.init(request:request,step:Int32(f.step),offset:Int32(f.offset),count:Int32(f.count))}
   try autoreleasepool {
    try guarder.check("prefill segment reassembly",64*1024*1024)
    var pieces=[MLXArray]()
    for f in frames {guard let x=try data.transmit(nil,source:0,pos:posFor(f),check:check)else{throw GemmaFault.schema};pieces.append(x);try chunkState.complete(f)}
    let x=concatenated(pieces,axis:1);eval(x);pieces.removeAll();try gneed(x.shape==[1,turn.count,2816] && segment.position==0,.sequence)
    let y=try segment.forward(x,position:0,logicalPrefill:split ? turn.count:nil)
    try guarder.check("prefill segment output",64*1024*1024)
    for f in frames {let z=y[.ellipsis,f.offset..<f.offset+f.count,0...];_=try data.transmit(z,source:1,pos:posFor(f),check:check)}
   }
   guard let last=frames.last else{throw GemmaFault.schema}
   let first=try data.decision(nil,pos:posFor(last),stop:false,check:check);try chunkState.decision(token:Int(first[3]),stop:first[4]==1,frame:last);tokens.append(first[3])
   while chunkState.phase != .finished {
    let frame=try chunkState.next(),p=posFor(frame);try gneed(frame.kind == .decode,.sequence)
    setenv("GEMMA_CANONICAL_MODE","Gemma4-ref-M6-12core-ctx320-v2",1);unsetenv("GEMMA_LOGICAL_PREFILL_M")
    try autoreleasepool{guard let x=try data.transmit(nil,source:0,pos:p,check:check)else{throw GemmaFault.schema};let y=try segment.forward(x,position:frame.offset);_=try data.transmit(y,source:1,pos:p,check:check)}
    try chunkState.complete(frame)
    let d=try data.decision(nil,pos:p,stop:false,check:check);try chunkState.decision(token:Int(d[3]),stop:d[4]==1,frame:frame);tokens.append(d[3])
   }
   try data.finish(tokens,request:request,check:check);try segment.reset()
   let m=Memory.snapshot(),proof=try WarmReset(baseline:UInt64(segment.residentBaseline),active:UInt64(m.activeMemory),cache:UInt64(m.cacheMemory))
   try state.reset(proof,request:request)
   try gaudit(auditPath,"warm_turn_reset",["request":request,"tokens":tokens,"resident":segment.resident,"baseline":proof.baseline,"active":proof.active,"cache":proof.cache])
   try data.send("WARM_RESET",pos,proof.payload,check:check);let ack=try data.receive("WARM_RESET_ACK",pos,24,check:check);try gneed(ack==proof.payload,.integrity)
  }
  segment.clear();gsync();let m=Memory.snapshot(),end=GemmaTCPChannel.Position(request:state.lastRequest,step:-1,offset:0,count:0)
  try state.clean(active:UInt64(m.activeMemory),cache:UInt64(m.cacheMemory),request:state.lastRequest)
  try data.send("CLEAN",end,Data(),check:check);_=try data.receive("CLEAN_ACK",end,0,check:check)
  try gjson(guarder.telemetry().merging(["epoch":g.epoch,"phase":"PASS_STRICT_ZERO","warmCompleted":state.completed],uniquingKeysWith:{$1}),status);return
 }
 for (ordinal,prefill) in g.promptCounts.enumerated(){let request=Int32(2+ordinal);var offset=0,tokens=[Int32]();if ordinal>0{let pos=GemmaTCPChannel.Position(request:request,step:-1,offset:0,count:0);_=try data.receive("NEW_TURN",pos,0,check:check);try data.send("NEW_TURN_ACK",pos,Data(),check:check)}
  for i in 0..<g.maxTokens {let count=i==0 ? prefill:1,pos=GemmaTCPChannel.Position(request:request,step:Int32(i),offset:Int32(offset),count:Int32(count));try autoreleasepool{guard let x=try data.transmit(nil,source:0,pos:pos,check:check)else{throw GemmaFault.schema};let y=try segment.forward(x,position:offset);_=try data.transmit(y,source:1,pos:pos,check:check)};let d=try data.decision(nil,pos:pos,stop:false,check:check);offset+=count;tokens.append(d[3]);let stop=g.eosIDs.contains(Int(d[3])) || i+1==g.maxTokens;try gneed((d[4]==1)==stop,.sequence);if stop{break}}
  try data.finish(tokens,request:request,check:check);try segment.reset();try gaudit(auditPath,"turn_end",["request":request,"tokens":tokens,"eos":[1,106].contains(Int(tokens.last!)),"stopID":tokens.last!,"resident":segment.resident])
 }
 segment.clear();gsync();let m=Memory.snapshot();try gneed(m.activeMemory==0 && m.cacheMemory==0,.drain);let end=GemmaTCPChannel.Position(request:Int32(1+g.promptCounts.count),step:-1,offset:0,count:0);try data.send("CLEAN",end,Data(),check:check);_=try data.receive("CLEAN_ACK",end,0,check:check);try gjson(guarder.telemetry().merging(["epoch":g.epoch,"phase":"PASS_STRICT_ZERO"],uniquingKeysWith:{$1}),status)
}
#endif
