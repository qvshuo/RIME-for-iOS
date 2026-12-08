import Foundation
@testable import RimeEngine
import Testing

struct DictionaryReplacementTests {
    private struct CannotLoad: Error {}

    @Test("新版词库加载失败后，应恢复并重新加载旧词库")
    func rollbackOnActivationFailure() throws {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let active = root.appendingPathComponent("active")
        let staging = root.appendingPathComponent("staging")
        let files = FileManager.default
        defer { try? files.removeItem(at: root) }
        try files.createDirectory(at: active, withIntermediateDirectories: true)
        try files.createDirectory(at: staging, withIntermediateDirectories: true)
        let name = "revision"
        try "old".write(to: active.appendingPathComponent(name), atomically: true, encoding: .utf8)
        try "new".write(to: staging.appendingPathComponent(name), atomically: true, encoding: .utf8)

        var loaded: [String] = []
        #expect(throws: CannotLoad.self) {
            try DictionaryReplacement.install(from: staging, to: active) {
                let revision = try String(contentsOf: active.appendingPathComponent(name), encoding: .utf8)
                loaded.append(revision)
                if revision == "new" { throw CannotLoad() }
            }
        }
        #expect(loaded == ["new", "old"])
        #expect(!files.fileExists(atPath: staging.path))
        #expect(try String(contentsOf: active.appendingPathComponent(name), encoding: .utf8) == "old")
    }
}
