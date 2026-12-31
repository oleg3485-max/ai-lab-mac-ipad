import Foundation
import MLX
struct MuseKVCheckpoint {
 enum Fault:Error{case identity,shape,precision,budget}
 let layers:[Int],offset:Int,caches:[Int:MuseChatLayerMath.Cache]
 static let allowed=[Array(0..<24),Array(24..<42),Array(42..<52)]
 static func logicalBytes(layers:Int,offset:Int)throws->UInt64{guard [24,18,10].contains(layers),(0...320).contains(offset)else{throw Fault.shape};return UInt64(layers*offset*2*2*128*4)}
 static func trim(_ source:[Int:MuseChatLayerMath.Cache],layers:[Int],from:Int,to:Int,check:(String,UInt64)throws->Void)throws->MuseKVCheckpoint{
  guard allowed.contains(layers),source.keys.sorted()==layers,(1...320).contains(from),(1...from).contains(to)else{throw Fault.identity}
  // Prospective old/new coexistence + host and GPU copies. Caller owns preexisting source separately.
  let allocated=UInt64(try MuseKVAllocationProof.allocatedBytes(layers:layers.count,offset:to))
  try check("kv_checkpoint_copy_budget",allocated*3+UInt64(layers.count)*8192)
  MuseDual.sync();try check("kv_checkpoint_copy_synced",allocated*3+UInt64(layers.count)*8192)
  var result=[Int:MuseChatLayerMath.Cache]()
  for layer in layers{
   guard let cache=source[layer],cache.k.shape==[1,2,from,128],cache.v.shape==cache.k.shape,cache.k.dtype == .float32,cache.v.dtype == .float32 else{throw Fault.shape}
   try check("kv_checkpoint_layer_copy",allocated*3)
   // Materialize a separate owned prefix, not a view retaining the rejected generated suffix.
   let ka=cache.k[0...,0...,0..<to,0...].asArray(Float.self),va=cache.v[0...,0...,0..<to,0...].asArray(Float.self)
   guard ka.count==2*to*128,va.count==ka.count,ka.allSatisfy({$0.isFinite}),va.allSatisfy({$0.isFinite})else{throw Fault.precision}
   let k=MLXArray(ka,[1,2,to,128]),v=MLXArray(va,[1,2,to,128]);eval(k,v);MLX.Stream.gpu.synchronize()
   guard k.shape==[1,2,to,128],v.shape==k.shape,k.dtype == .float32,v.dtype == .float32 else{throw Fault.shape}
   result[layer] = .init(k:k,v:v)
  }
  try check("kv_checkpoint_materialized",0)
  return .init(layers:layers,offset:to,caches:result)
 }
}
