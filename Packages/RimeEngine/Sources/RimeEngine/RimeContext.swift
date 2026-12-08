import Foundation
import Observation
import Synchronization
@preconcurrency import RimeEngineC

@Observable
public final class RimeContext: @unchecked Sendable {
    public static let shared = RimeContext()

    let rimeAPI: RimeApi_stdbool = rime_get_api_stdbool()!.pointee
    let lock = NSRecursiveLock()
    private let sessionOwner = Mutex<UUID?>(nil)

    let contextRevision = Mutex<UInt64>(0)
    @ObservationIgnored var isSetup = false
    @MainActor @ObservationIgnored var startup: Task<Void, Never>?
    @ObservationIgnored var isReady = false
    @ObservationIgnored var session: RimeSessionId = 0
    @ObservationIgnored var literalComposition: String?
    @ObservationIgnored var pendingAsciiMode: Bool = false

    let candidateBatchSize = 77

    public internal(set) var candidates: [String] = []
    public internal(set) var preedit: String = ""
    public internal(set) var hasPreedit = false
    public internal(set) var highlightedCandidateIndex: Int = 0
    @ObservationIgnored public internal(set) var commitText: String = ""

    let logURL = RimePaths.logDirectory.appendingPathComponent("engine.log")

    public func claimSession(_ owner: UUID) {
        sessionOwner.withLock { $0 = owner }
    }

    public func releaseSession(_ owner: UUID) {
        sessionOwner.withLock { current in
            guard current == owner else { return }
            current = nil
            destroySession()
        }
    }

    public func log(_ message: String) {
        let line = "[\(Date.now.ISO8601Format())] \(message)"
        line.withCString { str in
            fputs(str, stderr)
            fputs("\n", stderr)
        }
    }

    public func exportLogURL() -> URL {
        logURL
    }

    public func redirectStderrToLogFile() {
        EngineLogCapture.shared.start(at: logURL)
    }

    private init() {}
}

extension RimeContext {
    public enum RimeError: Error, LocalizedError {
        case missingDictionary
        case syncFailed
        case dictionaryInUse
        case dictionaryLoadFailed

        public var errorDescription: String? {
            switch self {
            case .missingDictionary: return "词库尚未安装。"
            case .syncFailed: return "词库合并失败。"
            case .dictionaryInUse: return "请先完成当前输入，再更新词库。"
            case .dictionaryLoadFailed: return "无法加载新词库。"
            }
        }
    }
}
