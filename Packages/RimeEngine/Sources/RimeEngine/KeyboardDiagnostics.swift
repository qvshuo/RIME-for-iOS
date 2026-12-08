import Foundation
import Darwin
import Synchronization

public final class KeyboardDiagnostics: Sendable {
    public static let shared = KeyboardDiagnostics(
        directory: RimePaths.logDirectory.appendingPathComponent("Keyboard", isDirectory: true)
    )

    let directory: URL
    private let lock = Mutex(())
    private var logURL: URL { directory.appendingPathComponent("keyboard.log") }
    private var markerURL: URL { directory.appendingPathComponent("session.json") }
    private let file: BoundedLogFile

    private struct Session: Codable {
        let pid: Int32
        let id: String
    }

    init(directory: URL) {
        self.directory = directory
        file = BoundedLogFile(url: directory.appendingPathComponent("keyboard.log"))
    }

    public func record(_ message: String) {
        lock.withLock { _ in append(message) }
    }

    public func beginSession(_ id: String) {
        lock.withLock { _ in
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if let data = try? Data(contentsOf: markerURL),
               let previous = try? JSONDecoder().decode(Session.self, from: data),
               previous.pid != getpid(), kill(previous.pid, 0) == -1, errno == ESRCH {
                append("上次运行未完成清理，可能由系统回收；崩溃原因请查看系统诊断。")
            }
            if let data = try? JSONEncoder().encode(Session(pid: getpid(), id: id)) {
                try? data.write(to: markerURL, options: .atomic)
            }
            append("键盘启动")
        }
    }

    public func endSession(_ id: String) {
        lock.withLock { _ in
            guard let data = try? Data(contentsOf: markerURL),
                  let current = try? JSONDecoder().decode(Session.self, from: data), current.id == id else { return }
            append("键盘控制器释放")
            try? FileManager.default.removeItem(at: markerURL)
        }
    }

    public func snapshot() -> String {
        lock.withLock { _ in
            let engineLog = RimeContext.shared.exportLogURL()
            let sources = [
                logURL,
                engineLog,
                logURL.appendingPathExtension("old"),
                engineLog.appendingPathExtension("old")
            ]
            return sources.compactMap { url -> String? in
                let contents = BoundedLogFile.readTail(url, maxBytes: file.limit)
                guard !contents.isEmpty else { return nil }
                return "--- \(url.lastPathComponent) ---\n" + contents
            }.joined(separator: "\n\n")
        }
    }

    private func append(_ message: String) {
        try? file.append(Data("[\(Date.now.ISO8601Format())] \(message)\n".utf8))
    }
}
