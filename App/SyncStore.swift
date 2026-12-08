import Foundation
import Observation
import RimeEngine
import RimeSync

struct PendingSync: Codable, Equatable {
    enum Stage: Codable, Equatable {
        case awaitingMerge
        case readyToUpload(phraseConflict: Bool)
    }

    static let directory = URL.applicationSupportDirectory.appendingPathComponent("RIMEForiOS/PendingSync")
    static let input = directory.appendingPathComponent("Incoming")
    static let receiving = directory.appendingPathComponent("Receiving")
    static let export = directory.appendingPathComponent("Export")
    private static let record = directory.appendingPathComponent("Operation.json")

    let id: UUID
    let server: String
    let username: String
    let path: String?
    let device: String
    var stage: Stage

    init(credentials: WebDAVCredentials, stage: Stage = .awaitingMerge) {
        id = UUID()
        server = credentials.baseURL
        username = credentials.username
        path = credentials.syncPath
        device = credentials.resolvedInstallationID
        self.stage = stage
    }

    func matches(_ credentials: WebDAVCredentials?) -> Bool {
        guard let credentials else { return false }
        return credentials.baseURL == server && credentials.username == username
            && credentials.syncPath == path && credentials.resolvedInstallationID == device
    }

    func save() throws {
        try ProtectedFiles.writeJSON(self, to: Self.record)
    }

    static func load() throws -> Self? {
        try ProtectedFiles.readJSON(Self.self, from: record)
    }

    static func resetDirectory() throws {
        try ProtectedFiles.resetExcludedDirectory(at: directory)
    }
}

@MainActor
@Observable
final class SyncStore {
    struct Draft: Equatable {
        var server = ""
        var username = ""
        var password = ""
        var path = ""
        var device = ""
    }

    private let configuration: WebDAVConfigurationService
    var draft = Draft()
    private(set) var saved: WebDAVCredentials?
    private(set) var pending: PendingSync?
    let session = ManagementSession()
    @ObservationIgnored private var activeTask: Task<Void, Never>?

    private(set) var isValidating = false
    private(set) var isTransferring = false
    private(set) var configurationMessage: FeedbackMessage?
    private(set) var syncMessage: FeedbackMessage?

    var isBusy: Bool { activeTask != nil || session.isBusy }

    var hasUnsavedChanges: Bool {
        guard let saved else { return true }
        return (try? draftCredentials.resolved(fallbackPassword: saved.password)) != saved
    }

    private var draftCredentials: WebDAVCredentials {
        WebDAVCredentials(
            baseURL: draft.server,
            username: draft.username,
            password: draft.password,
            syncPath: draft.path,
            installationID: draft.device
        )
    }

    init(configuration: WebDAVConfigurationService = WebDAVConfigurationService()) {
        self.configuration = configuration
    }

    func load() {
        do {
            applyCredentials(try configuration.load())
            pending = try PendingSync.load()
        } catch {
            configurationMessage = FeedbackMessage(error.localizedDescription, tone: .error)
        }
    }

    func cancelOngoingWork() {
        activeTask?.cancel()
        activeTask = nil
        isValidating = false
        isTransferring = false
        draft.password = ""
    }

    func saveConfiguration() {
        guard !isBusy, hasUnsavedChanges else { return }
        session.finish()
        isValidating = true
        configurationMessage = FeedbackMessage("正在验证服务器连接…", tone: .info)
        let credentials = draftCredentials
        activeTask = Task {
            defer { activeTask = nil; isValidating = false }
            do {
                if let pending {
                    let resolved = try credentials.resolved(fallbackPassword: saved?.password)
                    guard pending.matches(resolved) else {
                        configurationMessage = FeedbackMessage("请先完成或放弃待处理的同步，再修改配置。", tone: .warning)
                        return
                    }
                }
                applyCredentials(try await configuration.save(credentials))
                AppDiagnostics.record("已验证 WebDAV 配置")
                configurationMessage = FeedbackMessage("已验证并保存配置。", tone: .success)
            } catch is CancellationError {
                configurationMessage = nil
            } catch {
                configurationMessage = FeedbackMessage(error.localizedDescription, tone: .error)
            }
        }
    }

    func deleteConfiguration() {
        guard pending == nil, !isBusy else { return }
        do {
            try configuration.delete()
            applyCredentials(nil)
            configurationMessage = FeedbackMessage("已移除配置。", tone: .info)
        } catch {
            configurationMessage = FeedbackMessage(error.localizedDescription, tone: .error)
        }
    }

    func startSync() {
        guard let saved, !isBusy else { return }
        session.finish()
        isTransferring = true
        syncMessage = FeedbackMessage("正在下载云端数据…", tone: .info)
        AppDiagnostics.record("开始下载同步数据")
        activeTask = Task {
            defer { activeTask = nil; isTransferring = false }
            do {
                try PendingSync.resetDirectory()
                try await WebDAVSyncOperation(credentials: saved).download(to: PendingSync.input)
                try Task.checkCancellation()
                AppDiagnostics.record("同步数据下载完成")
                let job = PendingSync(credentials: saved)
                syncMessage = nil
                exchange(job, input: PendingSync.input)
            } catch is CancellationError {
                try? FileManager.default.removeItem(at: PendingSync.input)
                syncMessage = nil
            } catch {
                try? FileManager.default.removeItem(at: PendingSync.input)
                AppDiagnostics.record("同步数据下载失败")
                syncMessage = FeedbackMessage("无法下载云端数据（本机词库未改动）：\(error.localizedDescription)", tone: .error)
            }
        }
    }

    func queryPendingStatus() {
        guard let pending, !isBusy else { return }
        exchange(pending, input: nil)
    }

    func retryUpload() {
        guard let pending, !isBusy else { return }
        upload(pending)
    }

    func abandonPendingSync() {
        guard !isBusy else { return }
        do {
            try PendingSync.resetDirectory()
            pending = nil
            syncMessage = FeedbackMessage("已放弃未完成的同步。", tone: .warning)
        } catch {
            syncMessage = FeedbackMessage(error.localizedDescription, tone: .error)
        }
    }

    private func exchange(_ job: PendingSync, input: URL?) {
        try? FileManager.default.removeItem(at: PendingSync.receiving)
        let onResult: @MainActor (ManagementSyncExchange) -> Void = { [weak self] result in
            guard let self else { return }
            try? FileManager.default.removeItem(at: PendingSync.input)
            switch result {
            case .exported(let conflict):
                do {
                    if FileManager.default.fileExists(atPath: PendingSync.export.path) {
                        try FileManager.default.removeItem(at: PendingSync.export)
                    }
                    try FileManager.default.moveItem(at: PendingSync.receiving, to: PendingSync.export)
                    var updated = job
                    updated.stage = .readyToUpload(phraseConflict: conflict)
                    try updated.save()
                    self.pending = updated
                    self.upload(updated)
                } catch {
                    self.syncMessage = FeedbackMessage("词库已合并，请检查同步状态以继续上传。", tone: .warning)
                }
            case .running:
                self.syncMessage = FeedbackMessage("词库仍在合并中，请稍后检查。", tone: .warning)
            case .unknown, .interrupted:
                self.clear(job)
                self.syncMessage = FeedbackMessage("无法确认上次合并结果，请查看日志后再决定是否重试。", tone: .warning)
            case .error(let error):
                if input != nil { self.clear(job) }
                self.syncMessage = FeedbackMessage(error, tone: .error)
            }
        }

        if let input, let saved {
            session.runSync(
                id: job.id,
                installationID: saved.resolvedInstallationID,
                input: input,
                output: PendingSync.receiving,
                onDispatch: {
                    try job.save()
                    self.pending = job
                },
                onResult: onResult
            )
        } else {
            session.querySyncStatus(id: job.id, output: PendingSync.receiving, onResult: onResult)
        }
    }

    private func upload(_ job: PendingSync) {
        guard let saved, job.matches(saved) else { return }
        session.finish()
        isTransferring = true
        syncMessage = FeedbackMessage("正在上传同步数据…", tone: .info)
        AppDiagnostics.record("开始上传同步数据")
        let conflict: Bool
        if case .readyToUpload(let phraseConflict) = job.stage {
            conflict = phraseConflict
        } else {
            conflict = false
        }
        activeTask = Task {
            defer { activeTask = nil; isTransferring = false }
            do {
                try await WebDAVSyncOperation(credentials: saved).upload(from: PendingSync.export)
                try PendingSync.resetDirectory()
                pending = nil
                AppDiagnostics.record("同步数据上传完成")
                syncMessage = conflict
                    ? FeedbackMessage("词库已同步。自定义短语存在差异，已保留本机内容。", tone: .warning)
                    : FeedbackMessage("同步已完成。", tone: .success)
            } catch is CancellationError {
                syncMessage = nil
            } catch {
                AppDiagnostics.record("同步数据上传失败，保留待上传数据")
                syncMessage = FeedbackMessage("本机词库已更新，但上传未完成：\(error.localizedDescription)", tone: .error)
            }
        }
    }

    private func clear(_ job: PendingSync) {
        guard pending?.id == job.id else { return }
        do {
            try PendingSync.resetDirectory()
            pending = nil
        } catch {
            syncMessage = FeedbackMessage(error.localizedDescription, tone: .error)
        }
    }

    private func applyCredentials(_ credentials: WebDAVCredentials?) {
        saved = credentials
        draft = Draft(
            server: credentials?.baseURL ?? "",
            username: credentials?.username ?? "",
            password: "",
            path: credentials?.syncPath ?? "",
            device: credentials?.installationID ?? ""
        )
    }
}
