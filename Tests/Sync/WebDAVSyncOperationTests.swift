import Foundation
import RimeEngine
import Testing
@testable import RimeSync

struct WebDAVSyncOperationTests {
    private actor Server: WebDAVTransport {
        let failDownload: Bool
        let failUpload: Bool
        var missingDirectories: Set<String>
        var uploads: [String: Data] = [:]
        var directories: [String] = []

        init(failDownload: Bool = false, failUpload: Bool = false, missingDirectories: Set<String> = []) {
            self.failDownload = failDownload
            self.failUpload = failUpload
            self.missingDirectories = missingDirectories
        }

        func listDirectory(relativePath: String) async throws -> [WebDAVClient.Entry] {
            if relativePath == "nested/Rime_Sync" {
                return [.init(name: "foreign", isDirectory: true), .init(name: "own", isDirectory: true)]
            }
            return [.init(name: "custom_phrase.txt", isDirectory: false), .init(name: "private.txt", isDirectory: false)]
        }

        func download(relativePath: String, to file: URL) async throws {
            if failDownload { throw URLError(.cannotConnectToHost) }
            try Data("foreign phrases".utf8).write(to: file)
        }

        func upload(relativePath: String, file: URL) async throws {
            if failUpload { throw URLError(.cannotConnectToHost) }
            let directory = relativePath.split(separator: "/").dropLast().joined(separator: "/")
            if missingDirectories.contains(directory) {
                throw WebDAVClient.WebDAVError.serverError(statusCode: 404)
            }
            uploads[relativePath] = try Data(contentsOf: file)
        }

        func createDirectory(relativePath: String) async throws {
            directories.append(relativePath)
            missingDirectories.remove(relativePath)
        }
    }

    private func operation(server: Server) -> WebDAVSyncOperation {
        WebDAVSyncOperation(client: server, root: "nested/Rime_Sync", installationID: "own")
    }

    @Test("下载只取其他设备的目标文件")
    func downloadFiltersFiles() async throws {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let server = Server()
        try await operation(server: server).download(to: root)
        #expect(try FileManager.default.subpathsOfDirectory(atPath: root.path).sorted() == ["foreign", "foreign/custom_phrase.txt"])
    }

    @Test("下载失败保留错误，不发起上传")
    func failedDownload() async throws {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let server = Server(failDownload: true)
        await #expect(throws: URLError.self) { try await operation(server: server).download(to: root) }
        #expect(await server.uploads.isEmpty)
    }

    @Test("目录已存在时乐观并发上传不发送 MKCOL")
    func optimisticUploadSkipsMKCOL() async throws {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for name in ["luna_pinyin_extended.userdb.txt", "custom_phrase.txt", "private.txt"] {
            try Data(name.utf8).write(to: root.appendingPathComponent(name))
        }
        let server = Server()
        try await operation(server: server).upload(from: root)
        #expect(await server.uploads.keys.sorted() == ["nested/Rime_Sync/own/custom_phrase.txt", "nested/Rime_Sync/own/luna_pinyin_extended.userdb.txt"])
        #expect(await server.directories.isEmpty)
    }

    @Test("远端目录缺失时自动创建嵌套目录并重试上传")
    func uploadCreatesMissingDirectoriesOn404() async throws {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for name in ["luna_pinyin_extended.userdb.txt", "custom_phrase.txt"] {
            try Data(name.utf8).write(to: root.appendingPathComponent(name))
        }
        let server = Server(missingDirectories: ["nested/Rime_Sync/own"])
        try await operation(server: server).upload(from: root)
        #expect(await server.directories == ["nested", "nested/Rime_Sync", "nested/Rime_Sync/own"])
        #expect(await server.uploads.keys.sorted() == ["nested/Rime_Sync/own/custom_phrase.txt", "nested/Rime_Sync/own/luna_pinyin_extended.userdb.txt"])
    }

    @Test("短语冲突保留本机版本，多份相同远端短语可以导入")
    func resolvesPhraseConflictsWithoutDeviceOrder() throws {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let local = root.appendingPathComponent("iPhone")
        let first = root.appendingPathComponent("Mac")
        let second = root.appendingPathComponent("PC")
        try Data("相同短语".utf8).write(to: first)
        try Data("相同短语".utf8).write(to: second)
        #expect(RimeSyncFiles.phraseDecision(local: local, remote: [first, second]) == .importFile(first))
        try Data("本机短语".utf8).write(to: local)
        #expect(RimeSyncFiles.phraseDecision(local: local, remote: [first, second]) == .conflict)
        #expect(RimeSyncFiles.phraseDecision(local: local, remote: [second, first]) == .conflict)
        try FileManager.default.removeItem(at: local)
        try Data("不同短语".utf8).write(to: second)
        #expect(RimeSyncFiles.phraseDecision(local: local, remote: [first, second]) == .conflict)
    }

    @Test("上传失败后，已有导出可原样重试")
    func retryExport() async throws {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("custom_phrase.txt")
        let data = Data("local phrases".utf8)
        try data.write(to: file)
        await #expect(throws: URLError.self) { try await operation(server: Server(failUpload: true)).upload(from: root) }
        #expect(try Data(contentsOf: file) == data)
        let server = Server()
        try await operation(server: server).upload(from: root)
        #expect(await server.uploads["nested/Rime_Sync/own/custom_phrase.txt"] == data)
    }
}
