import CryptoKit
import Foundation
import Observation
import RimeEngine
import ZIPFoundation

@MainActor
@Observable
final class DictionaryStore {
    enum State: Equatable {
        case idle
        case preparing(String)
        case readyToInstall(commit: String)
    }

    private static let commitKey = "RIME.dictionaryCommit"

    private(set) var installedCommit: String = UserDefaults.standard.string(forKey: commitKey) ?? ""
    private(set) var state: State = .idle
    private(set) var feedback: FeedbackMessage?
    let session = ManagementSession()
    @ObservationIgnored private var prepareTask: Task<Void, Never>?

    var isInstalled: Bool { !installedCommit.isEmpty }
    var shortCommit: String? { installedCommit.isEmpty ? nil : String(installedCommit.prefix(7)) }

    var isPreparing: Bool {
        if case .preparing = state { return true }
        return false
    }

    func restorePreparedIfNeeded() {
        if let recovered = DictionaryPreparation.preparedCommit, recovered != installedCommit {
            state = .readyToInstall(commit: recovered)
        }
    }

    func downloadAndInstall(keyboardEnabled: Bool) {
        guard !isPreparing, !session.isBusy else { return }
        session.finish()
        feedback = nil
        prepareTask = Task {
            defer { prepareTask = nil }
            await performPreparation(keyboardEnabled: keyboardEnabled)
        }
    }

    func checkAndUpdate(keyboardEnabled: Bool) {
        guard !isPreparing, !session.isBusy else { return }
        session.finish()
        feedback = nil
        prepareTask = Task {
            defer { prepareTask = nil }
            state = .preparing("正在检查更新…")
            do {
                let latest = try await DictionaryPreparation.latestEnhancedCommit()
                try Task.checkCancellation()
                if latest.sha != installedCommit {
                    await performPreparation(preloadedCommit: latest, keyboardEnabled: keyboardEnabled)
                    return
                }
                guard keyboardEnabled else {
                    state = .idle
                    feedback = FeedbackMessage("词库已是最新版本。", tone: .info)
                    return
                }
                state = .idle
                session.fetchDictionaryStatus { result in
                    switch result {
                    case .success(let activeCommit):
                        self.setInstalledCommit(activeCommit ?? "")
                        if activeCommit == latest.sha {
                            self.state = .idle
                            self.feedback = FeedbackMessage("词库已是最新版本。", tone: .info)
                        } else {
                            self.prepareTask = Task {
                                defer { self.prepareTask = nil }
                                await self.performPreparation(preloadedCommit: latest, keyboardEnabled: keyboardEnabled)
                            }
                        }
                    case .failure(let error):
                        self.state = .idle
                        self.feedback = FeedbackMessage(error.localizedDescription, tone: .error)
                    }
                }
            } catch is CancellationError {
                state = .idle
            } catch {
                state = .idle
                feedback = FeedbackMessage(DictionaryPreparation.errorMessage(for: error), tone: .error)
            }
        }
    }

    func install(commit: String) {
        guard !isPreparing, !session.isBusy else { return }
        feedback = nil
        session.installDictionary(commit: commit, from: DictionaryPreparation.directory) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let active) where active == commit:
                let wasInstalled = self.isInstalled
                self.setInstalledCommit(commit)
                AppDiagnostics.record("词库已安装：\(commit.prefix(7))")
                try? FileManager.default.removeItem(at: DictionaryPreparation.directory)
                self.state = .idle
                self.feedback = FeedbackMessage(
                    wasInstalled ? "词库已更新至 \(commit.prefix(7))。" : "词库已安装。",
                    tone: .success
                )
            case .success:
                self.state = .readyToInstall(commit: commit)
            case .failure(let error):
                self.state = .readyToInstall(commit: commit)
                self.feedback = FeedbackMessage(error.localizedDescription, tone: .error)
            }
        }
    }

    private func performPreparation(preloadedCommit: DictionaryPreparation.Commit? = nil, keyboardEnabled: Bool) async {
        state = .preparing("正在检查更新…")
        do {
            let commit = try await DictionaryPreparation.prepare(
                installedCommit: installedCommit,
                preloadedCommit: preloadedCommit
            ) { [weak self] progress in
                self?.state = .preparing(progress)
            }
            guard let commit else {
                state = .idle
                feedback = FeedbackMessage("词库已是最新版本。", tone: .info)
                return
            }
            state = .readyToInstall(commit: commit)
            if keyboardEnabled {
                install(commit: commit)
            }
        } catch is CancellationError {
            state = .idle
        } catch {
            state = .idle
            feedback = FeedbackMessage(DictionaryPreparation.errorMessage(for: error), tone: .error)
        }
    }

    private func setInstalledCommit(_ commit: String) {
        installedCommit = commit
        UserDefaults.standard.set(commit, forKey: Self.commitKey)
    }
}

private enum DictionaryPreparation {
    static let directory = RimePaths.preparedDictionaryDirectory

    static var preparedCommit: String? {
        guard RimePaths.isDictionaryReady(at: directory) else { return nil }
        return RimePaths.dictionaryCommit(at: directory)
    }

    private struct Source: Decodable {
        let url: URL
        let files: [String: String]
    }

    struct Commit: Decodable, Sendable {
        struct Metadata: Decodable, Sendable {
            struct Tree: Decodable, Sendable { let sha: String }
            let tree: Tree
        }

        let sha: String
        let commit: Metadata
    }

    private struct Tree: Decodable {
        struct Entry: Decodable {
            let path: String
            let mode: String
            let sha: String
            let size: Int?
        }

        let truncated: Bool
        let tree: [Entry]
    }

    private enum Integrity: Sendable {
        case sha256(String)
        case gitBlob(sha: String, size: Int)
    }

    private struct DownloadItem: Sendable {
        let url: URL
        let destination: URL
        let integrity: Integrity
    }

    private enum PreparationError: Error, LocalizedError {
        case rateLimited
        case httpStatus(Int)
        case corruptedFile

        var errorDescription: String? {
            switch self {
            case .rateLimited: "请求过于频繁，请稍后再试。"
            case .httpStatus(let code): "无法下载词库（HTTP \(code)）。"
            case .corruptedFile: "词库文件校验未通过，请重试。"
            }
        }
    }

    static func errorMessage(for error: Error) -> String {
        if error is PreparationError {
            return error.localizedDescription
        }
        return "无法准备词库：\(error.localizedDescription)"
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 300
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    private static let enhancedRepository = "qvshuo/luna-pinyin-enhanced"
    private static let enhancedRootFiles: Set<String> = [
        "default.custom.yaml", "luna_pinyin.custom.yaml", "luna_pinyin_extended.dict.yaml",
        "enhanced.gram", "melt_eng.dict.yaml", "melt_eng.schema.yaml"
    ]
    private static let runtimeItems = ["build", "opencc", "lua", "enhanced.gram"]

    private static let openCC = URL(string: "https://github.com/BYVoid/OpenCC/releases/download/ver.1.4.2/OpenCC-1.4.2-windows-x64-portable.zip")!
    private static let openCCDigest = "dab0142ff6401219a5e556cee215323753eeac38752dde4cfddf8035746605f1"
    private static let enhancedAPI = "https://api.github.com/repos/\(enhancedRepository)"

    static func latestEnhancedCommit() async throws -> Commit {
        let commits = try await github([Commit].self, from: URL(string: enhancedAPI + "/commits?per_page=1")!)
        guard let latest = commits.first, isGitHash(latest.sha), isGitHash(latest.commit.tree.sha) else {
            throw URLError(.cannotParseResponse)
        }
        return latest
    }

    static func prepare(installedCommit: String, preloadedCommit: Commit? = nil,
                        progress: @MainActor @Sendable (String) -> Void) async throws -> String? {
        let latest: Commit
        if let preloadedCommit {
            latest = preloadedCommit
        } else {
            await progress("正在检查更新…")
            latest = try await latestEnhancedCommit()
        }
        let commit = latest.sha
        if commit == installedCommit { return nil }
        if RimePaths.isDictionaryReady(at: directory), RimePaths.dictionaryCommit(at: directory) == commit {
            return commit
        }

        let files = FileManager.default
        let root = directory.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        let source = root.appendingPathComponent("source")
        let runtime = root.appendingPathComponent("runtime")
        try files.createDirectory(at: source, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }

        guard let manifest = Bundle.main.url(forResource: "DictionarySources", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        let base = try JSONDecoder().decode(Source.self, from: Data(contentsOf: manifest))
        let (enhanced, entries) = try await enhancedSource(for: latest)
        let archive = root.appendingPathComponent("opencc.zip")
        let downloads: [DownloadItem] = base.files.sorted { $0.key < $1.key }.map { name, digest in
            let url = name.split(separator: "/").reduce(base.url) { $0.appendingPathComponent(String($1)) }
            return DownloadItem(url: url, destination: source.appendingPathComponent(name), integrity: .sha256(digest))
        } + entries.compactMap { entry in
            guard let size = entry.size else { return nil }
            let url = entry.path.split(separator: "/").reduce(enhanced) { $0.appendingPathComponent(String($1)) }
            return DownloadItem(url: url, destination: source.appendingPathComponent(entry.path),
                                integrity: .gitBlob(sha: entry.sha, size: size))
        } + [
            DownloadItem(url: openCC, destination: archive, integrity: .sha256(openCCDigest))
        ]
        for targetDir in Set(downloads.map { $0.destination.deletingLastPathComponent() }) {
            try files.createDirectory(at: targetDir, withIntermediateDirectories: true)
        }
        let total = downloads.count
        var completed = 0
        await progress("正在下载词库（0/\(total)）…")
        try await withThrowingTaskGroup(of: Void.self) { group in
            var iterator = downloads.makeIterator()
            for _ in 0..<6 {
                guard let item = iterator.next() else { break }
                group.addTask { try await fetch(item) }
            }
            while try await group.next() != nil {
                completed += 1
                await progress("正在下载词库（\(completed)/\(total)）…")
                if let item = iterator.next() {
                    group.addTask { try await fetch(item) }
                }
            }
        }
        let converters = source.appendingPathComponent("opencc")
        try files.createDirectory(at: converters, withIntermediateDirectories: true)
        let zip = try Archive(url: archive, accessMode: .read)
        for entry in zip where entry.type == .file && entry.path.hasPrefix("share/opencc/") {
            let name = String(entry.path.dropFirst("share/opencc/".count))
            guard !name.contains("/"), !name.hasSuffix("_jieba.json"),
                  name.hasSuffix(".ocd2") || name.hasSuffix(".json") else { continue }
            _ = try zip.extract(entry, to: converters.appendingPathComponent(name))
        }

        let patch = source.appendingPathComponent("default.custom.yaml")
        let text = try String(contentsOf: patch, encoding: .utf8)
        try text
            .replacingOccurrences(of: "    - schema: japanese\r\n", with: "")
            .replacingOccurrences(of: "    - schema: japanese\n", with: "")
            .write(to: patch, atomically: true, encoding: .utf8)

        await progress("正在准备词库…")
        try await Task.detached(priority: .userInitiated) {
            try RimeDictionaryDeployment.compile(source: source, workspace: root.appendingPathComponent("work"))
        }.value
        try Task.checkCancellation()

        try files.createDirectory(at: runtime, withIntermediateDirectories: true)
        for item in runtimeItems {
            let src = source.appendingPathComponent(item)
            if files.fileExists(atPath: src.path) {
                try files.moveItem(at: src, to: runtime.appendingPathComponent(item))
            }
        }
        try commit.write(to: runtime.appendingPathComponent(RimePaths.dictionaryCommitFile), atomically: true, encoding: .utf8)
        guard RimePaths.isDictionaryReady(at: runtime) else {
            throw PreparationError.corruptedFile
        }

        if files.fileExists(atPath: directory.path) {
            _ = try files.replaceItemAt(directory, withItemAt: runtime)
        } else {
            try files.createDirectory(at: directory.deletingLastPathComponent(), withIntermediateDirectories: true)
            try files.moveItem(at: runtime, to: directory)
        }
        return commit
    }

    private static func enhancedSource(for latest: Commit) async throws -> (URL, [Tree.Entry]) {
        let treeURL = URL(string: enhancedAPI + "/git/trees/\(latest.commit.tree.sha)?recursive=1")!
        let tree = try await github(Tree.self, from: treeURL)
        let entries = tree.tree.filter {
            guard ["100644", "100755"].contains($0.mode), let size = $0.size, size >= 0,
                  isGitHash($0.sha) else { return false }
            if enhancedRootFiles.contains($0.path) { return true }
            guard RimeSyncFiles.isSafeRelativePath($0.path, maxComponents: 2, allowHidden: false) else { return false }
            let components = $0.path.split(separator: "/", omittingEmptySubsequences: false)
            guard components.count == 2 else { return false }
            switch components[0] {
            case "cn_dicts", "en_dicts": return components[1].hasSuffix(".dict.yaml")
            case "lua": return components[1].hasSuffix(".lua")
            default: return false
            }
        }
        guard !tree.truncated, enhancedRootFiles.isSubset(of: Set(entries.map(\.path))),
              let url = URL(string: "https://raw.githubusercontent.com/\(enhancedRepository)/\(latest.sha)/") else {
            throw URLError(.cannotParseResponse)
        }
        return (url, entries.sorted { $0.path < $1.path })
    }

    private static func github<Value: Decodable>(_ type: Value.Type, from url: URL) async throws -> Value {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if http.statusCode == 429 || (http.statusCode == 403 && http.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0") {
            throw PreparationError.rateLimited
        }
        guard http.statusCode == 200 else { throw PreparationError.httpStatus(http.statusCode) }
        return try JSONDecoder().decode(type, from: data)
    }

    private static func isGitHash(_ value: String) -> Bool {
        value.utf8.count == 40 && value.allSatisfy(\.isHexDigit)
    }

    private static func fetch(_ item: DownloadItem) async throws {
        let (temporary, response) = try await session.download(from: item.url)
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard http.statusCode == 200 else { throw PreparationError.httpStatus(http.statusCode) }
        switch item.integrity {
        case .sha256(let digest):
            try verify(temporary, matches: digest, using: SHA256())
        case .gitBlob(let sha, let size):
            guard try temporary.resourceValues(forKeys: [.fileSizeKey]).fileSize == size else {
                throw PreparationError.corruptedFile
            }
            var hash = Insecure.SHA1()
            hash.update(data: Data("blob \(size)\0".utf8))
            try verify(temporary, matches: sha, using: hash)
        }
        try FileManager.default.moveItem(at: temporary, to: item.destination)
    }

    private static func verify<H: HashFunction>(_ file: URL, matches digest: String, using algorithm: H) throws {
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        var hash = algorithm
        while let chunk = try input.read(upToCount: 1_048_576), !chunk.isEmpty { hash.update(data: chunk) }
        guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == digest else {
            throw PreparationError.corruptedFile
        }
    }
}
