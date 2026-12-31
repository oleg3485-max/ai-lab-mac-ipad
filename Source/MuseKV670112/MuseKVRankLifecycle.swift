import Foundation
import CryptoKit
import MLX
/// Shared source-only lifecycle; caller must use authenticated channel rank and retain exclusive ownership.
final class MuseKVRankLifecycle {
 enum Fault:Error{case identity,phase,shape,drain,budget}
 let rank:Int,layers:[Int],epoch:String,modelTemplateSHA:String
 private let key:SymmetricKey
 private var oldPrompt:[Int32]=[],oldRequestID:String?=nil,checkpoint:MuseKVCheckpoint?=nil
 private var proposalRaw:Data?=nil,ownVote:Data?=nil,prepared:MuseKVCheckpoint?=nil,proposalAt:Double?=nil,pendingRequestID:String?=nil
 private var active=false,closed=false,used=Set<String>()
 init(rank:Int,epoch:String,modelTemplateSHA:String,key:SymmetricKey)throws{guard (0...2).contains(rank),!epoch.isEmpty,MuseKVTransaction.validSHA(modelTemplateSHA) else{throw Fault.identity};self.rank=rank;self.layers=MuseKVTransaction.groups[rank];self.epoch=epoch;self.modelTemplateSHA=modelTemplateSHA;self.key=key}
 func beginCold(requestID:String)throws {guard !closed,!active,oldRequestID==nil,!requestID.isEmpty,used.insert(requestID).inserted else{throw Fault.phase};active=true;pendingRequestID=requestID}
 /// Copy only verified prompt prefix, not any generated reasoning. Original arrays are explicitly released.
 /// Caller must verify active allocation after its other arrays are released.
 func endTurn(requestID:String,prompt:[Int32],evaluatedOffset:Int,source:inout [Int:MuseChatLayerMath.Cache],keep:Bool,check:(String,UInt64)throws->Void)throws{
  guard !closed,active,pendingRequestID==requestID,!prompt.isEmpty,prompt.count<=evaluatedOffset,evaluatedOffset<=320,source.keys.sorted()==layers else{throw Fault.phase}
  _=try MuseKVTransaction.tokenSHA(prompt);checkpoint=nil;prepared=nil;proposalRaw=nil;ownVote=nil;proposalAt=nil
  if keep{checkpoint=try MuseKVCheckpoint.trim(source,layers:layers,from:evaluatedOffset,to:prompt.count,check:check)}
  source.removeAll();MLX.Stream.gpu.synchronize();try check("kv_turn_checkpoint_complete",0)
  oldPrompt=prompt;oldRequestID=requestID;pendingRequestID=nil;active=false
 }
 /// A benign absent cache or insufficient exact shared prefix yields authenticated vote=0.
 /// Resource/identity/auth failures throw and never convert to a success vote.
 func prepare(_ raw:Data,current:[Int32],requestID:String,now:Double,check:(String,UInt64)throws->Void)throws->Data{
  guard !closed,!active,proposalRaw==nil,let prior=oldRequestID,!used.contains(requestID)else{throw Fault.phase}
  let p=try MuseKVTransaction.open(raw,key:key,domain:"AI_LAB_KV_R2_PROPOSAL:",type:MuseKVTransaction.Proposal.self)
  let offsets=checkpoint.map{Array(repeating:$0.offset,count:layers.count)} ?? []
  let voteRaw=try MuseKVTransaction.prepareVote(raw,key:key,rank:rank,epoch:epoch,requestID:requestID,priorRequestID:prior,modelTemplateSHA:modelTemplateSHA,previous:oldPrompt,current:current,localOffsets:offsets)
  let vote=try MuseKVTransaction.open(voteRaw,key:key,domain:"AI_LAB_KV_R2_VOTE:",type:MuseKVTransaction.Vote.self)
  prepared=nil
  if vote.acceptedOffset>0{guard let cp=checkpoint,cp.offset>=p.offset else{throw Fault.shape};if cp.offset==p.offset{prepared=cp}else{prepared=try MuseKVCheckpoint.trim(cp.caches,layers:layers,from:cp.offset,to:p.offset,check:check)}}
  proposalRaw=raw;ownVote=voteRaw;proposalAt=now;pendingRequestID=requestID;return voteRaw
 }
 /// Commit is exactly once and only after all votes were authenticated by coordinator.
 func apply(_ raw:Data,now:Double,check:(String,UInt64)throws->Void)throws->(Int,[Int:MuseChatLayerMath.Cache]){
  guard !closed,!active,let p=proposalRaw,let own=ownVote,let at=proposalAt,let request=pendingRequestID,!used.contains(request) else{throw Fault.phase}
  let offset=try MuseKVTransaction.verifyCommit(raw,proposalRaw:p,ownVoteRaw:own,key:key,now:now,receivedProposalAt:at)
  var selected=[Int:MuseChatLayerMath.Cache]()
  if offset>0{guard let cp=prepared,cp.offset==offset,cp.layers==layers,cp.caches.keys.sorted()==layers else{throw Fault.shape};selected=cp.caches}
  checkpoint=nil;prepared=nil;proposalRaw=nil;ownVote=nil;proposalAt=nil;used.insert(request);active=true;MLX.Stream.gpu.synchronize();try check("kv_commit_selected",0);return(offset,selected)
 }
 func close(){checkpoint=nil;prepared=nil;oldPrompt=[];oldRequestID=nil;proposalRaw=nil;ownVote=nil;proposalAt=nil;pendingRequestID=nil;active=false;closed=true;MLX.Stream.gpu.synchronize()}
}
