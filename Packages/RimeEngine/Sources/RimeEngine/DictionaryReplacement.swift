import Darwin
import Foundation

enum DictionaryReplacement {
    static func install(from staging: URL, to destination: URL, activate: () throws -> Void) throws {
        let files = FileManager.default
        var removeStaging = true
        defer {
            if removeStaging { try? files.removeItem(at: staging) }
        }
        let replacing = files.fileExists(atPath: destination.path)
        if replacing {
            try exchange(staging, destination)
        } else {
            try files.moveItem(at: staging, to: destination)
        }
        do {
            try activate()
        } catch {
            if replacing {
                removeStaging = false
                try exchange(staging, destination)
                removeStaging = true
                try activate()
            } else {
                try files.moveItem(at: destination, to: staging)
            }
            throw error
        }
    }

    private static func exchange(_ staging: URL, _ destination: URL) throws {
        guard renameatx_np(AT_FDCWD, staging.path, AT_FDCWD, destination.path, UInt32(RENAME_SWAP)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
}
