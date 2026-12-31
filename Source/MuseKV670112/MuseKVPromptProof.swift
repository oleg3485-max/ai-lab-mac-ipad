import Foundation
import CryptoKit

struct MuseKVPromptProof: Codable, Equatable {
    static let templatePin = "ea996e9c9830d740c1527fbd51a3dd88ef2633bbfce9a6e969b2d617af5f5be3"
    static func make(epoch:String,requestID:String,promptIDs:[Int32])throws->Self {
        let p=Self(epoch:epoch,requestID:requestID,modelTemplateSHA:templatePin,promptIDs:promptIDs,promptSHA:try MuseKVTransaction.tokenSHA(promptIDs)); _=try p.validate(epoch:epoch,requestID:requestID,modelTemplateSHA:templatePin,expectedCount:promptIDs.count); return p
    }
    let epoch: String
    let requestID: String
    let modelTemplateSHA: String
    let promptIDs: [Int32]
    let promptSHA: String

    func validate(epoch: String, requestID: String, modelTemplateSHA: String, expectedCount: Int) throws -> [Int32] {
        guard !epoch.isEmpty, !requestID.isEmpty, MuseKVTransaction.validSHA(modelTemplateSHA), self.epoch == epoch else { throw Fault.invalid }
        guard self.requestID == requestID else { throw Fault.invalid }
        guard self.modelTemplateSHA == modelTemplateSHA else { throw Fault.invalid }
        guard !promptIDs.isEmpty else { throw Fault.invalid }
        guard promptIDs.count == expectedCount, (1...320).contains(expectedCount) else { throw Fault.invalid }
        guard promptIDs.allSatisfy({ $0 >= 0 && $0 < 202048 }) else { throw Fault.invalid }
        
        var bytes = Data()
        for id in promptIDs {
            var le = id.littleEndian
            withUnsafeBytes(of: &le) {
                bytes.append(contentsOf: $0)
            }
        }
        let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        guard digest == self.promptSHA else { throw Fault.invalid }
        return promptIDs
    }
    enum Fault: Error { case invalid }
}


