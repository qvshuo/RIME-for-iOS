import Foundation
import Testing
import Synchronization
@testable import RimeSync

@MainActor
struct SyncSettingsTests {
    private func store() -> WebDAVCredentialStore {
        WebDAVCredentialStore(fileURL: URL.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("credentials.json"))
    }

    @Test("连接成功才保存，留空保留旧密码，重复保存不联网")
    func successfulSave() async throws {
        let storage = store()
        defer { try? storage.delete() }
        let requests = Mutex(0)
        let service = WebDAVConfigurationService(store: storage, testConnection: { _ in requests.withLock { $0 += 1 } })
        let draft = WebDAVCredentials(baseURL: " example.com/dav ", username: " Alice ", password: " p ")
        let saved = try await service.save(draft)
        #expect(saved.baseURL == "https://example.com/dav")
        #expect(saved.username == "Alice")
        #expect(saved.password == " p ")
        #expect(try service.load() == saved)
        _ = try await service.save(draft)
        #expect(requests.withLock { $0 } == 1)

        let updated = try await service.save(WebDAVCredentials(baseURL: draft.baseURL, username: "Updated", password: ""))
        #expect(updated.password == " p ")
        #expect(try WebDAVCredentials(baseURL: draft.baseURL, username: "Updated", password: "").resolved(fallbackPassword: saved.password) == updated)
        #expect(try service.resolve(WebDAVCredentials(baseURL: draft.baseURL, username: "Updated", password: "")) == updated)
        #expect(try service.load() == updated)
        #expect(requests.withLock { $0 } == 2)
        try service.delete()
        #expect(try service.load() == nil)
    }

    @Test("连接失败或取消保留旧凭据", arguments: [URLError.Code.timedOut, .notConnectedToInternet, .cancelled])
    func failedSave(code: URLError.Code) async throws {
        let storage = store()
        defer { try? storage.delete() }
        let original = WebDAVCredentials(baseURL: "https://old.example", username: "old", password: "old")
        try storage.save(original)
        let service = WebDAVConfigurationService(store: storage, testConnection: { _ in throw URLError(code) })
        await #expect(throws: URLError.self) {
            _ = try await service.save(WebDAVCredentials(baseURL: "new.example", username: "new", password: ""))
        }
        #expect(try storage.load() == original)
    }

    @Test("非法配置不发起连接，也不写入文件")
    func invalidSave() async throws {
        let storage = store()
        let service = WebDAVConfigurationService(store: storage, testConnection: { _ in Issue.record("不应测试连接") })
        await #expect(throws: WebDAVCredentials.ValidationError.self) {
            _ = try await service.save(WebDAVCredentials(baseURL: "http://example.com", username: "u", password: "p"))
        }
        #expect(try storage.load() == nil)
    }

    @Test("凭据往返与删除，空目录采用默认值")
    func credentialRoundTrip() throws {
        let storage = store()
        defer { try? storage.delete() }
        let credentials = try WebDAVCredentials(baseURL: "example.com", username: "u", password: "秘密🔐", syncPath: " ", installationID: " ").validated()
        try storage.save(credentials)
        #expect(try storage.load() == credentials)
        #expect(credentials.syncPath == nil)
        #expect(credentials.installationID == nil)
        try storage.delete()
        #expect(try storage.load() == nil)
    }

    @Test("新建服务实例能直接读取应用已保存的完整配置")
    func reopensPersistedCredentials() throws {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("credentials.json")
        let credentials = WebDAVCredentials(baseURL: "https://example.com/dav", username: "u", password: "p",
                                            syncPath: "Sync", installationID: "Phone")
        try WebDAVCredentialStore(fileURL: file).save(credentials)
        let service = WebDAVConfigurationService(store: WebDAVCredentialStore(fileURL: file), testConnection: { _ in
            Issue.record("读取已保存配置无需联网")
        })
        #expect(try service.load() == credentials)
    }

    @Test("拒绝不安全目录、带认证与查询串的服务器地址")
    func validation() {
        for server in ["http://example.com", "https://u:p@example.com", "https://example.com?x=1", "https://example.com/#fragment"] {
            #expect(throws: WebDAVCredentials.ValidationError.self) {
                try WebDAVCredentials(baseURL: server, username: "u", password: "p").validated()
            }
        }
        for id in ["../other", "a/b", "a\\b", ".", ".."] {
            #expect(throws: WebDAVCredentials.ValidationError.self) {
                try WebDAVCredentials(baseURL: "https://example.com", username: "u", password: "p", installationID: id).validated()
            }
        }
    }
}
