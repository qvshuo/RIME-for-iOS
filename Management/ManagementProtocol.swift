import CryptoKit
import Foundation
import Network

enum ManagementRequest: Codable, Sendable {
    case dictionaryStatus
    case installDictionary(commit: String)
    case logs
    case sync(UUID, installationID: String)
    case syncStatus(UUID)
}

enum ManagementSyncStatus: String, Codable, Sendable {
    case running, interrupted, unknown
}

enum ManagementReply: Codable, Sendable {
    case dictionaryTransfer
    case dictionaryInstalled(String?)
    case syncInput
    case syncExport(phraseConflict: Bool)
    case logs(Data)
    case sync(ManagementSyncStatus)
    case error(String)
}

enum ManagementAccess {
    static func deniedReply(to invitation: String) -> String { invitation + ":access-denied" }
}

enum ManagementIdentity {
    static let key: SymmetricKey = {
        let bundle = Bundle.main.bundleURL.resolvingSymlinksInPath()
        let app = bundle.pathExtension == "appex"
            ? bundle.deletingLastPathComponent().deletingLastPathComponent() : bundle
        return SymmetricKey(data: Data(app.path.utf8))
    }()
}

struct ManagementInvitation: Equatable {
    enum Peer: String { case app, keyboard }

    static let marker = "RIME-MANAGEMENT-2"
    let port: NWEndpoint.Port
    let nonce: UUID

    private var message: String { "\(Self.marker):\(port.rawValue):\(nonce.uuidString)" }

    func text(key: SymmetricKey) -> String {
        let mac = HMAC<SHA256>.authenticationCode(for: Data(message.utf8), using: key)
        return message + ":" + Data(mac).base64EncodedString()
    }

    static func verified(_ text: String, key: SymmetricKey) -> Self? {
        let fields = text.split(separator: ":", omittingEmptySubsequences: false)
        guard fields.count == 4, fields[0] == Substring(marker),
              let number = UInt16(fields[1]), number != 0, let port = NWEndpoint.Port(rawValue: number),
              let nonce = UUID(uuidString: String(fields[2])),
              let mac = Data(base64Encoded: String(fields[3])) else { return nil }
        let invitation = Self(port: port, nonce: nonce)
        guard HMAC<SHA256>.isValidAuthenticationCode(mac, authenticating: Data(invitation.message.utf8),
                                                      using: key) else { return nil }
        return invitation
    }

    func proof(for peer: Peer, key: SymmetricKey) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: peerMessage(peer), using: key))
    }

    func accepts(_ proof: Data, from peer: Peer, key: SymmetricKey) -> Bool {
        HMAC<SHA256>.isValidAuthenticationCode(proof, authenticating: peerMessage(peer), using: key)
    }

    private func peerMessage(_ peer: Peer) -> Data { Data("\(peer.rawValue):\(message)".utf8) }
}

enum ManagementWire {
    static let address = NWEndpoint.Host.ipv4(.loopback)
    static let queue = DispatchQueue(label: "art.anjing.rimeios.management", qos: .userInitiated)
    private static let maximum = 5 * 1024 * 1024

    static func send<T: Encodable>(_ value: T, on connection: NWConnection) async throws {
        let encoded = try JSONEncoder().encode(value)
        guard encoded.count <= maximum else { throw CocoaError(.fileWriteOutOfSpace) }
        var size = UInt32(encoded.count).bigEndian
        var packet = withUnsafeBytes(of: &size) { Data($0) }
        packet.append(encoded)
        try await sendBytes(packet, on: connection)
    }

    static func sendBytes(_ packet: Data, on connection: NWConnection) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: packet, completion: .contentProcessed { error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            })
        }
    }

    static func receive<T: Decodable>(_ type: T.Type, on connection: NWConnection) async throws -> T {
        let header = try await read(4, on: connection)
        let size = header.reduce(0) { ($0 << 8) | Int($1) }
        guard (1...maximum).contains(size) else { throw CocoaError(.coderReadCorrupt) }
        let payload = try await read(size, on: connection)
        return try JSONDecoder().decode(type, from: payload)
    }

    static func read(_ size: Int, on connection: NWConnection) async throws -> Data {
        guard size > 0 else { return Data() }
        var buffer = Data()
        buffer.reserveCapacity(size)
        while buffer.count < size {
            let remaining = size - buffer.count
            let chunk = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
                connection.receive(minimumIncompleteLength: 1, maximumLength: remaining) { data, _, _, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else if let data, !data.isEmpty {
                        continuation.resume(returning: data)
                    } else {
                        continuation.resume(throwing: URLError(.networkConnectionLost))
                    }
                }
            }
            buffer.append(chunk)
        }
        return buffer
    }
}
