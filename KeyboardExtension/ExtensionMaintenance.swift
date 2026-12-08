import Foundation
import Network
import Observation
import RimeEngine

enum ManagementOutcome {
    case reply(ManagementReply)
    case streamed
}

@MainActor
@Observable
final class ExtensionMaintenance {
    static let shared = ExtensionMaintenance()
    nonisolated static let queue = DispatchQueue(label: "art.anjing.rimeios.librime.maintenance")

    enum Activity: Equatable {
        case idle
        case installingDictionary
        case syncing(UUID)
    }

    private struct Record: Codable {
        enum Phase: String, Codable { case applying, exported, unknown }

        let id: UUID
        let phase: Phase
        let phraseConflict: Bool
    }

    private static let directory = RimePaths.dictionaryDirectory.deletingLastPathComponent()
        .appendingPathComponent("SyncTransfer", isDirectory: true)

    private(set) var activity: Activity = .idle
    private(set) var isRunning = false
    var isBusy: Bool { activity != .idle }

    private init() {}

    func dictionaryStatus() async -> ManagementOutcome {
        guard !isBusy else { return .reply(.error("正在执行其他任务，请稍后再试。")) }
        return .reply(.dictionaryInstalled(await RimeContext.shared.activeDictionaryCommit()))
    }

    func installDictionary(commit: String, on connection: NWConnection) async throws -> ManagementOutcome {
        switch activity {
        case .syncing:
            return .reply(.error("请等待同步完成后再更新词库。"))
        case .installingDictionary:
            return .reply(.error("词库正在安装中。"))
        case .idle:
            break
        }
        activity = .installingDictionary
        defer { activity = .idle; isRunning = false }

        let destination = RimePaths.dictionaryDirectory
        if RimePaths.dictionaryCommit(at: destination) == commit,
           await RimeContext.shared.activeDictionaryCommit() == commit {
            return .reply(.dictionaryInstalled(commit))
        }

        let staging = destination.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        do {
            try await ManagementWire.send(ManagementReply.dictionaryTransfer, on: connection)
            try await ManagementFileTransfer.receive(at: staging, content: .dictionary, on: connection)
            guard RimePaths.dictionaryCommit(at: staging) == commit else {
                throw CocoaError(.fileReadCorruptFile)
            }
        } catch {
            try? FileManager.default.removeItem(at: staging)
            throw error
        }

        isRunning = true
        try await RimeContext.shared.installDictionary(from: staging)
        KeyboardDiagnostics.shared.record("已启用词库 \(commit.prefix(7))")
        return .reply(.dictionaryInstalled(commit))
    }

    func runSync(_ id: UUID, installationID: String, on connection: NWConnection) async throws -> ManagementOutcome {
        if isBusy || record()?.id == id {
            return try await syncStatus(id, on: connection)
        }
        guard RimeSyncFiles.isInstallationID(installationID) else {
            return .reply(.error("设备标识无效。"))
        }
        activity = .syncing(id)
        defer { activity = .idle; isRunning = false }

        let directory = Self.directory
        let input = directory.appendingPathComponent("Incoming")
        let output = directory.appendingPathComponent("Export")
        let files = FileManager.default
        try ProtectedFiles.resetExcludedDirectory(at: directory)
        defer { try? files.removeItem(at: input) }

        try await ManagementWire.send(ManagementReply.syncInput, on: connection)
        try await ManagementFileTransfer.receive(at: input, content: .syncInput, on: connection)
        guard !RimeContext.shared.hasActiveComposition else {
            return .reply(.error("请先完成当前输入再同步。"))
        }
        try save(Record(id: id, phase: .applying, phraseConflict: false))
        isRunning = true
        KeyboardDiagnostics.shared.record("开始合并个人词库")
        await RimeContext.shared.start()
        let completed: Record
        do {
            let conflict = try await Self.merge(input: input, output: output, installationID: installationID)
            completed = Record(id: id, phase: .exported, phraseConflict: conflict)
            try save(completed)
            KeyboardDiagnostics.shared.record(conflict ? "个人词库已合并，自定义短语冲突" : "个人词库已合并")
        } catch {
            try? save(Record(id: id, phase: .unknown, phraseConflict: false))
            KeyboardDiagnostics.shared.record("无法确认个人词库维护结果")
            return .reply(.sync(.interrupted))
        }
        isRunning = false
        try await sendExport(completed, on: connection)
        return .streamed
    }

    func syncStatus(_ id: UUID, on connection: NWConnection) async throws -> ManagementOutcome {
        switch activity {
        case .syncing(let runningID):
            return .reply(runningID == id ? .sync(.running) : .error("另一项同步正在进行中。"))
        case .installingDictionary:
            return .reply(.error("请等待词库更新完成。"))
        case .idle:
            break
        }
        guard let record = record(), record.id == id else { return .reply(.sync(.unknown)) }
        guard record.phase == .exported else { return .reply(.sync(.interrupted)) }
        activity = .syncing(id)
        defer { activity = .idle }
        try await sendExport(record, on: connection)
        return .streamed
    }

    private func sendExport(_ record: Record, on connection: NWConnection) async throws {
        try await ManagementWire.send(ManagementReply.syncExport(phraseConflict: record.phraseConflict), on: connection)
        try await ManagementFileTransfer.send(
            directory: Self.directory.appendingPathComponent("Export"),
            content: .syncExport,
            on: connection
        )
    }

    private static func merge(input: URL, output: URL, installationID: String) async throws -> Bool {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                let context = RimeContext.shared
                let result = Result {
                    let files = FileManager.default
                    let remote = try files.contentsOfDirectory(at: input, includingPropertiesForKeys: nil)
                        .map { $0.appendingPathComponent(RimeSyncFiles.phrases) }
                        .filter { files.fileExists(atPath: $0.path) }
                    let user = RimePaths.userDataDirectory
                    let local = user.appendingPathComponent(RimeSyncFiles.phrases)
                    let phrases = RimeSyncFiles.phraseDecision(local: local, remote: remote)
                    let export = try context.syncUserData(staging: input, installationID: installationID)
                    try files.createDirectory(at: output, withIntermediateDirectories: true)
                    if case .importFile(let first) = phrases {
                        let temporary = user.appendingPathComponent(UUID().uuidString)
                        defer { try? files.removeItem(at: temporary) }
                        try files.copyItem(at: first, to: temporary)
                        try files.moveItem(at: temporary, to: local)
                    }
                    for name in RimeSyncFiles.names {
                        let source = name == RimeSyncFiles.phrases ? local : export.appendingPathComponent(name)
                        if files.fileExists(atPath: source.path) {
                            try files.copyItem(at: source, to: output.appendingPathComponent(name))
                        }
                    }
                    return phrases == .conflict
                }
                context.recreateSession()
                continuation.resume(with: result)
            }
        }
    }

    private func record() -> Record? {
        try? ProtectedFiles.readJSON(Record.self, from: Self.directory.appendingPathComponent("Record.json"))
    }

    private func save(_ record: Record) throws {
        try ProtectedFiles.writeJSON(record, to: Self.directory.appendingPathComponent("Record.json"))
    }
}
