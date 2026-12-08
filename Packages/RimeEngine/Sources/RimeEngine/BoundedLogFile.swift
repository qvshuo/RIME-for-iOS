import Foundation

public final class BoundedLogFile: @unchecked Sendable {
    let url: URL
    public let limit: Int
    private let lock = NSLock()
    private var handle: FileHandle?
    private var currentSize = 0

    public init(url: URL, limit: Int = 256 * 1024) {
        precondition(limit > 0)
        self.url = url
        self.limit = limit
    }

    deinit {
        try? handle?.close()
    }

    public func append(_ data: Data) throws {
        let chunk = data.suffix(limit)
        guard !chunk.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }

        if handle == nil {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let size = diskSize()
            if FileManager.default.fileExists(atPath: url.path), size + chunk.count <= limit {
                let opened = try FileHandle(forWritingTo: url)
                try opened.seekToEnd()
                handle = opened
                currentSize = size
            }
        }

        if let handle, currentSize + chunk.count <= limit {
            try handle.write(contentsOf: chunk)
            currentSize += chunk.count
            return
        }

        try? handle?.close()
        handle = nil
        let size = FileManager.default.fileExists(atPath: url.path) ? diskSize() : 0
        if size + chunk.count > limit {
            let old = url.appendingPathExtension("old")
            if FileManager.default.fileExists(atPath: old.path) {
                try FileManager.default.removeItem(at: old)
            }
            if size > limit {
                let reader = try FileHandle(forReadingFrom: url)
                defer { try? reader.close() }
                try reader.seek(toOffset: UInt64(size - limit))
                try (reader.read(upToCount: limit) ?? Data()).write(to: old)
                try FileManager.default.removeItem(at: url)
            } else if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.moveItem(at: url, to: old)
            }
        }

        try chunk.write(to: url)
        let opened = try FileHandle(forWritingTo: url)
        try opened.seekToEnd()
        handle = opened
        currentSize = chunk.count
    }

    private func diskSize() -> Int {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.size] as? NSNumber)?.intValue ?? 0
    }

    public static func readTail(_ url: URL, maxBytes: Int) -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return "" }
        let offset = size > UInt64(maxBytes) ? size - UInt64(maxBytes) : 0
        do {
            try handle.seek(toOffset: offset)
            var data = try handle.read(upToCount: maxBytes) ?? Data()
            if offset > 0, let newline = data.firstIndex(of: 10) {
                data = data.suffix(from: data.index(after: newline))
            }
            return String(decoding: data, as: UTF8.self)
        } catch {
            return ""
        }
    }
}
