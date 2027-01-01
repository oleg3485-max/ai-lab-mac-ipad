import Foundation
import MLX
import MLXNN

enum GemmaHead {
    static func embedding(_ ids:[Int32],_ a:[String:MLXArray]) throws -> MLXArray {
        guard !ids.isEmpty, ids.count<=GemmaMath.cap, ids.allSatisfy({$0>=0 && $0<Int32(GemmaMath.vocab)}) else {throw GemmaMath.Fault.context}
        var unique=[Int32](),positions=[Int32](),idx=[Int32:Int32]()
        for id in ids { if let p=idx[id] {positions.append(p)} else {let p=Int32(unique.count);idx[id]=p;unique.append(id);positions.append(p)} }
        let w=try GemmaMath.tensor(a,"embed_tokens.weight",[262144,352],.uint32),s=try GemmaMath.tensor(a,"embed_tokens.scales",[262144,44]),b=try GemmaMath.tensor(a,"embed_tokens.biases",[262144,44])
        let t=MLXArray(unique);let v=dequantized(w[t],scales:s[t],biases:b[t],groupSize:64,bits:4,mode:.affine,dtype:.bfloat16,stream:.gpu)
        let x=(v[MLXArray(positions)].reshaped(1,ids.count,GemmaMath.hidden)*Float(sqrt(Double(GemmaMath.hidden)))).asType(.bfloat16);eval(x);return x
    }
    static func logits(_ y:MLXArray,_ a:[String:MLXArray])throws->MLXArray {
        let x=try GemmaMath.norm(y,a,"norm");let last=x[.ellipsis,(x.dim(1)-1)..<x.dim(1),0...]
        let scores=try GemmaMath.qmm(last,a,"embed_tokens",GemmaMath.hidden,GemmaMath.vocab,4)
        let softcap = compile(shapeless: true) { (x: MLXArray) -> MLXArray in tanh(x/Float(30))*Float(30) }; let logits=softcap(scores);eval(logits);return logits
    }
}
