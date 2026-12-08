import Foundation
import RimeEngine

public struct WebDAVCredentials: Codable, Equatable, Sendable {
    static let defaultSyncPath = "Rime_Sync"
    static let defaultInstallationID = "iPhone"

    var resolvedSyncPath: String { syncPath ?? Self.defaultSyncPath }
    public var resolvedInstallationID: String { installationID ?? Self.defaultInstallationID }

    public let baseURL: String
    public let username: String
    public let password: String
    public let syncPath: String?
    public let installationID: String?

    public init(baseURL: String, username: String, password: String, syncPath: String? = nil, installationID: String? = nil) {
        self.baseURL = baseURL
        self.username = username
        self.password = password
        self.syncPath = syncPath
        self.installationID = installationID
    }

    public var normalizedBaseURL: String {
        baseURL.hasSuffix("/") ? baseURL : baseURL + "/"
    }

    public enum ValidationError: Error, LocalizedError {
        case missingFields, invalidServer, invalidPath, invalidInstallationID

        public var errorDescription: String? {
            switch self {
            case .missingFields: "请填写服务器地址、用户名和密码。"
            case .invalidServer: "请输入有效的 HTTPS 服务器地址。"
            case .invalidPath: "同步目录须为有效的相对路径，不能包含「.」或「..」。"
            case .invalidInstallationID: "设备标识不能包含斜杠或控制字符。"
            }
        }
    }

    public func resolved(fallbackPassword: String?) throws -> WebDAVCredentials {
        try WebDAVCredentials(
            baseURL: baseURL,
            username: username,
            password: password.isEmpty ? fallbackPassword ?? "" : password,
            syncPath: syncPath,
            installationID: installationID
        ).validated()
    }

    public func validated() throws -> WebDAVCredentials {
        let raw = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let user = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty, !user.isEmpty, !password.isEmpty else { throw ValidationError.missingFields }
        let address = raw.contains("://") ? raw : "https://" + raw
        guard let url = Self.httpsURL(address) else { throw ValidationError.invalidServer }
        let path = syncPath?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let id = installationID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard WebDAVClient.isSafeRelativePath(path.isEmpty ? Self.defaultSyncPath : path) else {
            throw ValidationError.invalidPath
        }
        guard RimeSyncFiles.isInstallationID(id.isEmpty ? Self.defaultInstallationID : id) else {
            throw ValidationError.invalidInstallationID
        }
        return WebDAVCredentials(
            baseURL: url.absoluteString,
            username: user,
            password: password,
            syncPath: path.isEmpty ? nil : path,
            installationID: id.isEmpty ? nil : id
        )
    }

    static func httpsURL(_ address: String) -> URL? {
        guard let url = URL(string: address), url.scheme?.lowercased() == "https",
              let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else { return nil }
        return url
    }
}
