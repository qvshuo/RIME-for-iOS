import CryptoKit
import Foundation
import Network
import Testing

struct ManagementInvitationTests {
    @Test("本机邀请只能用同一安装的身份验证，端口和操作编号不可替换")
    func validatesInstallationIdentity() throws {
        let key = SymmetricKey(data: Data(repeating: 1, count: 32))
        let otherKey = SymmetricKey(data: Data(repeating: 2, count: 32))
        let port = try #require(NWEndpoint.Port(rawValue: 41329))
        let nonce = UUID()
        let invitation = ManagementInvitation(port: port, nonce: nonce)
        let signed = invitation.text(key: key)

        #expect(ManagementInvitation.verified(signed, key: key) == invitation)
        #expect(ManagementInvitation.verified(signed, key: otherKey) == nil)
        #expect(ManagementInvitation.verified(signed.replacingOccurrences(of: ":41329:", with: ":41330:"), key: key) == nil)
        #expect(ManagementInvitation.verified(signed.replacingOccurrences(of: nonce.uuidString, with: UUID().uuidString), key: key) == nil)
        let proof = invitation.proof(for: .keyboard, key: key)
        #expect(invitation.accepts(proof, from: .keyboard, key: key))
        #expect(!invitation.accepts(proof, from: .app, key: key))
        #expect(!invitation.accepts(proof, from: .keyboard, key: otherKey))
    }
}
