import Foundation
import CryptoKit
import MLX
import MLXNN

// Gemma4 text-only 26B-A4B. Arithmetic follows installed mlx_lm.gemma4_text
// and the upstream MLX Swift implementation, retaining the V53 BF16 path.
// This code is a candidate: physical parity and guard validation are mandatory.
enum GemmaMath {
    enum Fault: Error { case shape, schema, precision, context, unsupported }
    static let hidden = 2816, heads = 16, cap = 2048, experts = 128, top = 8, group = 64
    static let vocab = 262144, inner = 2112, sparseInner = 704
    static let eps: Float = 1e-6
    typealias Guard = (String, UInt64) throws -> Void
    struct Cache { let k: MLXArray; let v: MLXArray; let position: Int; let index: Int }
    static func tensor(_ a: [String:MLXArray], _ key: String, _ shape: [Int], _ dtype: DType = .bfloat16) throws -> MLXArray {
        guard let w = a[key], w.shape == shape, w.dtype == dtype else { throw Fault.schema }; return w
    }
    static func norm(_ x: MLXArray, _ a:[String:MLXArray], _ key:String) throws -> MLXArray {
        let w = try tensor(a,key+".weight",[x.dim(-1)])
        return MLXFast.rmsNorm(x,weight:w,eps:eps,stream:.gpu)
    }
    static func qmm(_ x:MLXArray,_ a:[String:MLXArray],_ key:String,_ input:Int,_ output:Int,_ bits:Int) throws -> MLXArray {
        guard x.dtype == .bfloat16,x.dim(-1)==input,input%group==0,[4,8].contains(bits) else {throw Fault.shape}
        let w=try tensor(a,key+".weight",[output,input*bits/32],.uint32)
        let s=try tensor(a,key+".scales",[output,input/group]),b=try tensor(a,key+".biases",[output,input/group])
        return quantizedMM(x,w,scales:s,biases:b,transpose:true,groupSize:group,bits:bits,mode:.affine,stream:.gpu)
    }
    static func gather(_ x:MLXArray,_ a:[String:MLXArray],_ key:String,_ input:Int,_ output:Int,_ idx:MLXArray,_ sorted:Bool)throws->MLXArray {
        guard x.dtype == .bfloat16,x.dim(-1)==input,input%group==0 else{throw Fault.shape}
        let w=try tensor(a,key+".weight",[experts,output,input/8],.uint32)
        let s=try tensor(a,key+".scales",[experts,output,input/group]),b=try tensor(a,key+".biases",[experts,output,input/group])
        return gatherQuantizedMM(x,w,scales:s,biases:b,rhsIndices:idx,transpose:true,groupSize:group,bits:4,mode:.affine,sortedIndices:sorted,stream:.gpu)
    }
    static func rope(_ x:MLXArray,_ sliding:Bool,_ offset:Int)throws->MLXArray {
        if sliding {guard x.dim(-1)==256 else{throw Fault.shape};return MLXFast.RoPE(x,dimensions:256,traditional:false,base:10000,scale:1,offset:offset,stream:.gpu)}
        guard x.dim(-1)==512 else{throw Fault.shape}
        // Exact installed Python proportional implementation: first 64 angles use exponent 2i/512; remaining angles inf -> identity.
        let bits: [UInt32] = [0x3f800000,0x3f8718f9,0x3f8e96b2,0x3f967ec1,0x3f9ed70c,0x3fa7a5cd,0x3fb0f192,0x3fbac14e,0x3fc51c50,0x3fd00a51,0x3fdb9378,0x3fe7c060,0x3ff49a1b,0x40011521,0x40083d78,0x400fcb69,0x4017c496,0x40202ef3,0x402910c4,0x403270ab,0x403c55a5,0x4046c712,0x4051ccbd,0x405d6ede,0x4069b621,0x4076abb0,0x40822c99,0x40896470,0x409102bc,0x40990d2d,0x40a189c1,0x40aa7ece,0x40b3f300,0x40bded66,0x40c87570,0x40d392f8,0x40df4e48,0x40ebb022,0x40f8c1be,0x41034670,0x410a8de7,0x41123cb1,0x411a588b,0x4122e77f,0x412beff0,0x4135789b,0x413f889a,0x414a2771,0x41555d0a,0x416131c1,0x416dae69,0x417adc51,0x418462a8,0x418bb9e1,0x4193794e,0x419ba6b5,0x41a44832,0x41ad6431,0x41b70180,0x41c1274a,0x41cbdd1e,0x41d72afc,0x41e31950,0x41efb101]
        let freqs=MLXArray(bits.map{Float(bitPattern:$0)} + Array(repeating:Float.infinity,count:192))
        return MLXFast.RoPE(x,dimensions:512,traditional:false,base:nil,scale:1,offset:offset,freqs:freqs,stream:.gpu)
    }
    static func routed(_ x:MLXArray,_ a:[String:MLXArray])throws->(MLXArray,MLXArray) {
        let scale=try tensor(a,"router.scale",[hidden]);let per=try tensor(a,"router.per_expert_scale",[experts])
        let normalized=MLXFast.rmsNorm(x,weight:scale*Float(1/sqrt(Double(hidden))),eps:eps,stream:.gpu)
        let scores=try qmm(normalized,a,"router.proj",hidden,experts,8)
        // Match installed Python argpartition(scores, kth=-8) and the original order; no sorting of the final sum.
        let idx=argPartition(scores,kth:experts-top,axis:-1,stream:.gpu)[.ellipsis,(experts-top)..<experts]
        let val=takeAlong(scores,idx,axis:-1,stream:.gpu)
        let w=softmax(val,axis:-1)*per[idx]
        eval(idx,w);guard idx.shape == [1,x.dim(1),top],w.shape==idx.shape else{throw Fault.shape}
        return (idx,w)
    }
    static func sparse(_ x:MLXArray,_ a:[String:MLXArray],_ idx:MLXArray,_ weights:MLXArray,_ activation:(MLXArray,MLXArray)->MLXArray)throws->MLXArray {
        let l=x.dim(1);guard x.shape==[1,l,hidden],idx.shape==[1,l,top],weights.shape==idx.shape else{throw Fault.shape}
        var z=x.expandedDimensions(axis:-2).expandedDimensions(axis:-3), ix=idx;var inverse:MLXArray?=nil
        let sorted=idx.size>=64
        if sorted {
            let flat=idx.reshaped(-1);let order=argSort(flat,axis:-1);inverse=argSort(order,axis:-1)
            z=z.reshaped(l,1,hidden)[order.floorDivide(top)];ix=flat[order]
        }
        let up=try gather(z,a,"experts.switch_glu.up_proj",hidden,sparseInner,ix,sorted)
        let gate=try gather(z,a,"experts.switch_glu.gate_proj",hidden,sparseInner,ix,sorted)
        var y=try gather(activation(gate,up),a,"experts.switch_glu.down_proj",sparseInner,hidden,ix,sorted)
        if let inverse {y=y[inverse].reshaped(1,l,top,1,hidden)}
        y=y.squeezed(axis:-2)
        guard y.shape==[1,l,top,hidden] else{throw Fault.shape}
        return sum(y*weights.expandedDimensions(axis:-1),axis:-2)
    }
    static func trace(_ name:String,_ a:MLXArray,_ layer:Int,_ off:Int,_ n:Int)throws {
       guard layer==18 && off==0 && n>0 && n<=cap else{return}
       eval(a);MLX.Stream.gpu.synchronize();let v=a.asType(.float32).asArray(Float.self),d=v.withUnsafeBytes{Data($0)}
       let z:[String:Any]=["name":name,"count":v.count,"sha256":SHA256.hash(data:d).map{String(format:"%02x",$0)}.joined()]
       let row=try JSONSerialization.data(withJSONObject:z,options:[.sortedKeys])+Data([10])
       #if os(iOS)
       let url=FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0].appendingPathComponent("GEMMA_V1_680104/DIAG_SUBOP_680109.jsonl")
       if !FileManager.default.fileExists(atPath:url.path){FileManager.default.createFile(atPath:url.path,contents:nil)}
       let fh=try FileHandle(forWritingTo:url);defer{try? fh.close()};try fh.seekToEnd();try fh.write(contentsOf:row)
       #else
       print(String(decoding:row,as:UTF8.self).trimmingCharacters(in:.newlines))
       #endif
    }
    typealias Activation = (MLXArray,MLXArray)->MLXArray
    static func makeActivation()->Activation {
        return compile(shapeless: true) { (x: MLXArray, up: MLXArray) -> MLXArray in
            let t = clip(x,min:-10,max:10)
            let u = 1 + tanh(Float(sqrt(2.0 / Double.pi)) * (t + 0.044715 * t ** 3))
            let v = stopGradient(u)
            return (0.5 * x * v + 0.5 * t * (u-v)) * up
        }
    }
    static func block(_ x:MLXArray,_ a:[String:MLXArray],layer:Int,cache:Cache?,guardCheck:Guard,retainedActivation:Activation?=nil,logicalPrefill:Int?=nil)throws->(MLXArray,Cache) {
        guard (0..<30).contains(layer),x.ndim==3,x.dim(0)==1,x.dim(2)==hidden,x.dtype == .bfloat16 else{throw Fault.shape}
        let sliding=layer%6 != 5,d=sliding ? 256:512,kh=sliding ? 8:2,n=x.dim(1),off=cache?.position ?? 0
        guard n>0,off+n<=cap,a.count==(sliding ? 45:42) else{throw Fault.context}
        if let logicalPrefill {guard (194...1537).contains(logicalPrefill),cache==nil && off==0 && n==logicalPrefill else{throw Fault.context}}
        else {guard cache==nil || n==1 else{throw Fault.context}}
        try guardCheck("projection",UInt64(max(64*1024*1024,8*n*(hidden+heads*d+kh*d)*2)))
        let h=try norm(x,a,"input_layernorm")
        try trace("input",x,layer,off,n);try trace("h",h,layer,off,n)
        var q=try qmm(h,a,"self_attn.q_proj",hidden,heads*d,4).reshaped(1,n,heads,d)
        try trace("rawQ",q,layer,off,n)
        q=try norm(q,a,"self_attn.q_norm").transposed(0,2,1,3);q=try rope(q,sliding,off)
        try trace("q",q,layer,off,n)
        let rawK=try qmm(h,a,"self_attn.k_proj",hidden,kh*d,4).reshaped(1,n,kh,d)
        try trace("rawK",rawK,layer,off,n)
        var k=try norm(rawK,a,"self_attn.k_norm").transposed(0,2,1,3);k=try rope(k,sliding,off)
        let rawV=sliding ? try qmm(h,a,"self_attn.v_proj",hidden,kh*d,4).reshaped(1,n,kh,d) : rawK
        var v=MLXFast.rmsNorm(rawV,weight:MLXArray.mlxNone,eps:eps,stream:.gpu).transposed(0,2,1,3)
        try trace("k",k,layer,off,n);try trace("v",v,layer,off,n)
        // Official RotatingKVCache(keep=0): full prefill retained, single-token decode trims once then overwrites the ring in physical order.
        let window=1024
        var nextIndex=off+n
        if let c=cache {
          let stored=c.k.dim(2)
          guard c.position==off,c.k.shape==[1,kh,stored,d],c.v.shape==c.k.shape,c.k.dtype == .bfloat16,c.v.dtype == .bfloat16,n==1 else{throw Fault.shape}
          if sliding && off>=window {
            guard stored>=window && stored<=off else{throw Fault.context}
            let trim=stored-window
            let oldK=trim>0 ? c.k[.ellipsis,trim..<stored,0...] : c.k
            let oldV=trim>0 ? c.v[.ellipsis,trim..<stored,0...] : c.v
            let cursor=trim>0 ? window : c.index
            guard (0...window).contains(cursor) else{throw Fault.context}
            let idx=cursor==window ? 0:cursor
            try guardCheck("rotating KV replacement",UInt64(max(64*1024*1024,4*kh*window*d*2)))
            func replace(_ old:MLXArray,_ one:MLXArray)->MLXArray {var parts=[MLXArray]();if idx>0{parts.append(old[.ellipsis,0..<idx,0...])};parts.append(one);if idx+1<window{parts.append(old[.ellipsis,(idx+1)..<window,0...])};return concatenated(parts,axis:2)}
            k=replace(oldK,k);v=replace(oldV,v);nextIndex=idx+1
          } else {
            guard stored==off,c.index==off else{throw Fault.context}
            k=concatenated([c.k,k],axis:2);v=concatenated([c.v,v],axis:2)
          }
        }
        let K=k.dim(2),expectedK=sliding && off>0 ? min(window,off+n):off+n
        guard K==expectedK,k.shape==[1,kh,K,d],v.shape==k.shape,q.shape==[1,heads,n,d] else{throw Fault.shape}
        try guardCheck("attention",UInt64(max(64*1024*1024,4*heads*n*K*2+heads*n*d*4+(sliding && n>window ? n*K:0))))
        let mask:MLXFast.ScaledDotProductAttentionMaskMode
        if n==1 {mask = .none}
        else if sliding && n>window {let r=MLXArray(0..<n),left=r.expandedDimensions(axis:1),right=r.expandedDimensions(axis:0);mask = .array((left .>= right) .&& (left .< right+window))}
        else {mask = .causal}
        let att=MLXFast.scaledDotProductAttention(queries:q,keys:k,values:v,scale:1,mask:mask,stream:.gpu).transposed(0,2,1,3).reshaped(1,n,heads*d)
        try trace("att",att,layer,off,n)
        let p=try qmm(att,a,"self_attn.o_proj",heads*d,hidden,4);let res=x+(try norm(p,a,"post_attention_layernorm"))
        try trace("p",p,layer,off,n);try trace("res",res,layer,off,n)
        try guardCheck("dense_and_moe",UInt64(max(64*1024*1024,16*n*(hidden+top*sparseInner+inner)*2)))
        let activation = retainedActivation ?? makeActivation()
        let dn=try norm(res,a,"pre_feedforward_layernorm")
        let dg=try qmm(dn,a,"mlp.gate_proj",hidden,inner,8),du=try qmm(dn,a,"mlp.up_proj",hidden,inner,8)
        try trace("dg",dg,layer,off,n);try trace("du",du,layer,off,n)
        let dense=try norm(qmm(activation(dg,du),a,"mlp.down_proj",inner,hidden,8),a,"post_feedforward_layernorm_1")
        try trace("dense",dense,layer,off,n)
        let (ix,weights)=try routed(res,a);let sn=try norm(res,a,"pre_feedforward_layernorm_2")
        try trace("ix",ix,layer,off,n);try trace("weights",weights,layer,off,n);try trace("sn",sn,layer,off,n)
        let moe=try norm(sparse(sn,a,ix,weights,activation),a,"post_feedforward_layernorm_2")
        try trace("moe",moe,layer,off,n)
        let out=(res+(try norm(dense+moe,a,"post_feedforward_layernorm")))*(try tensor(a,"layer_scalar",[1]))
        eval(out,k,v);MLX.Stream.gpu.synchronize();try guardCheck("materialized",0)
        try trace("out",out,layer,off,n)
        guard out.dtype == .bfloat16,out.shape==x.shape else{throw Fault.precision};return (out,Cache(k:k,v:v,position:off+n,index:nextIndex))
    }
}
