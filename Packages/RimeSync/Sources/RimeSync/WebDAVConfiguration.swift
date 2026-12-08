import Foundation
import RimeEngine
import Synchronization

public final class WebDAVCredentialStore: Sendable {
    public static let shared = WebDAVCredentialStore(
        fileURL: URL.applicationSupportDirectory.appendingPathComponent("RIMEForiOS/WebDAVCredentials.json")
    )

    private let fileURL: URL
    private let lock = Mutex(())

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public func save(_ credentials: WebDAVCredentials) throws {
        try lock.withLock { _ in
            try ProtectedFiles.writeJSON(credentials, to: fileURL, protection: .completeFileProtectionUntilFirstUserAuthentication)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
            try ProtectedFiles.excludeFromBackup(fileURL)
        }
    }

    public func load() throws -> WebDAVCredentials? {
        try lock.withLock { _ in
            try ProtectedFiles.readJSON(WebDAVCredentials.self, from: fileURL)
        }
    }

    public func delete() throws {
        try lock.withLock { _ in
            guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
            try FileManager.default.removeItem(at: fileURL)
        }
    }
}

public struct WebDAVConfigurationService: Sendable {
    private let store: WebDAVCredentialStore
    private let testConnection: @Sendable (WebDAVCredentials) async throws -> Void

    public init(store: WebDAVCredentialStore = .shared,
                testConnection: (@Sendable (WebDAVCredentials) async throws -> Void)? = nil) {
        self.store = store
        self.testConnection = testConnection ?? { credentials in
            let client = WebDAVClient(credentials: credentials, requestTimeout: 15, resourceTimeout: 15)
            _ = try await client.listDirectory(relativePath: credentials.resolvedSyncPath)
        }
    }

    public func load() throws -> WebDAVCredentials? { try store.load() }
    public func delete() throws { try store.delete() }

    public func resolve(_ draft: WebDAVCredentials) throws -> WebDAVCredentials {
        try draft.resolved(fallbackPassword: try store.load()?.password)
    }

    public func save(_ draft: WebDAVCredentials) async throws -> WebDAVCredentials {
        let saved = try store.load()
        let credentials = try resolve(draft)
        if credentials != saved {
            try await testConnection(credentials)
            try Task.checkCancellation()
            try store.save(credentials)
        }
        return credentials
    }
}
