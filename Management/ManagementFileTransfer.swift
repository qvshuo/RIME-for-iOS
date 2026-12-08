import CryptoKit
import Foundation
import Network
import RimeEngine

enum ManagementFileTransfer {
    enum Content {
        case dictionary, syncInput, syncExport

        var byteLimit: Int { self == .dictionary ? 512 * 1_024 * 1_024 : 128 * 1_024 * 1_024 }

        func allows(_ path: String) -> Bool {
            guard RimeSyncFiles.isSafeRelativePath(path, maxComponents: 2, allowHidden: false) else { return false }
            let components = path.split(separator: "/", omittingEmptySubsequences: false)
            switch self {
            case .dictionary: return true
            case .syncInput: return components.count == 2 && RimeSyncFiles.names.contains(String(components[1]))
            case .syncExport: return components.count == 1 && RimeSyncFiles.names.contains(path)
            }
        }
    }

    private struct Entry: Codable {
        let path: String
        let size: Int
    }

    private static let chunkSize = 1_048_576

    static func send(directory: URL, content: Content, on connection: NWConnection) async throws {
        guard let paths = FileManager.default.enumerator(atPath: directory.path) else {
            throw CocoaError(.fileNoSuchFile)
        }
        let entries = try paths.compactMap { item -> Entry? in
            guard let path = item as? String else { return nil }
            let values = try directory.appendingPathComponent(path).resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard values.isRegularFile == true, let size = values.fileSize else { return nil }
            return Entry(path: path, size: size)
        }
        try validate(entries, content: content)
        try await ManagementWire.send(entries, on: connection)
        for entry in entries {
            let input = try FileHandle(forReadingFrom: directory.appendingPathComponent(entry.path))
            defer { try? input.close() }
            var hash = SHA256()
            var remaining = entry.size
            while remaining > 0 {
                try Task.checkCancellation()
                guard let chunk = try input.read(upToCount: min(chunkSize, remaining)), !chunk.isEmpty else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                hash.update(data: chunk)
                try await ManagementWire.sendBytes(chunk, on: connection)
                remaining -= chunk.count
            }
            try await ManagementWire.sendBytes(Data(hash.finalize()), on: connection)
        }
    }

    static func receive(at staging: URL, content: Content, on connection: NWConnection) async throws {
        let entries = try await ManagementWire.receive([Entry].self, on: connection)
        try validate(entries, content: content)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        for entry in entries {
            let location = staging.appendingPathComponent(entry.path)
            try FileManager.default.createDirectory(at: location.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: location)
            let output = try FileHandle(forWritingTo: location)
            defer { try? output.close() }
            var hash = SHA256()
            var remaining = entry.size
            while remaining > 0 {
                try Task.checkCancellation()
                let chunk = try await ManagementWire.read(min(chunkSize, remaining), on: connection)
                hash.update(data: chunk)
                try output.write(contentsOf: chunk)
                remaining -= chunk.count
            }
            let expected = try await ManagementWire.read(32, on: connection)
            guard Data(hash.finalize()) == expected else { throw CocoaError(.fileReadCorruptFile) }
        }
        guard content != .dictionary || RimePaths.isDictionaryReady(at: staging) else { throw CocoaError(.fileReadCorruptFile) }
        try Task.checkCancellation()
    }
    private static func validate(_ entries: [Entry], content: Content) throws {
        guard entries.count <= 256, content != .dictionary || !entries.isEmpty else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var paths = Set<String>()
        var remaining = content.byteLimit
        for entry in entries {
            guard content.allows(entry.path), paths.insert(entry.path).inserted,
                  (0...remaining).contains(entry.size) else { throw CocoaError(.fileReadCorruptFile) }
            remaining -= entry.size
        }
    }
}
