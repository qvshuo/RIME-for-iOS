import Foundation

public enum RimePaths {
    public static let dictionaryDirectory = URL.applicationSupportDirectory
        .appendingPathComponent("RIMEForiOS/Dictionary", isDirectory: true)

    public static let preparedDictionaryDirectory = URL.applicationSupportDirectory
        .appendingPathComponent("RIMEForiOS/PreparedDictionary", isDirectory: true)

    public static let dictionaryCommitFile = "dictionary-commit"

    public static func dictionaryCommit(at directory: URL) -> String? {
        try? String(contentsOf: directory.appendingPathComponent(dictionaryCommitFile), encoding: .utf8)
    }

    public static var sharedSupportDirectory: URL? {
        isDictionaryReady(at: dictionaryDirectory) ? dictionaryDirectory : nil
    }

    public static func isDictionaryReady(at directory: URL) -> Bool {
        let build = directory.appendingPathComponent("build")
        return ["default.yaml", "luna_pinyin.schema.yaml", "luna_pinyin_extended.table.bin",
                "luna_pinyin_extended.prism.bin", "melt_eng.table.bin"].allSatisfy {
            FileManager.default.fileExists(atPath: build.appendingPathComponent($0).path)
        }
    }

    public static let userDataDirectory = URL.applicationSupportDirectory
        .appendingPathComponent("RIMEForiOS/Rime", isDirectory: true)

    public static let logDirectory = URL.documentsDirectory
        .appendingPathComponent("Logs", isDirectory: true)

    public static var syncDirectory: URL {
        userDataDirectory.appendingPathComponent("sync", isDirectory: true)
    }
}

public enum ProtectedFiles {
    public static func excludeFromBackup(_ url: URL) throws {
        var target = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try target.setResourceValues(values)
    }

    public static func resetExcludedDirectory(at url: URL) throws {
        let files = FileManager.default
        if files.fileExists(atPath: url.path) { try files.removeItem(at: url) }
        try files.createDirectory(at: url, withIntermediateDirectories: true)
        try excludeFromBackup(url)
    }

    public static func writeJSON<T: Encodable>(_ value: T, to url: URL,
                                               protection: Data.WritingOptions = .completeFileProtection) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(value).write(to: url, options: [.atomic, protection])
    }

    public static func readJSON<T: Decodable>(_ type: T.Type, from url: URL) throws -> T? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode(type, from: Data(contentsOf: url))
    }
}
