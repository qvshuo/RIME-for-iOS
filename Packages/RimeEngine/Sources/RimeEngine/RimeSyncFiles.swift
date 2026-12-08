import Foundation

public enum RimeSyncFiles {
    public static let phrases = "custom_phrase.txt"
    public static let names = Set(["luna_pinyin_extended.userdb.txt", phrases])

    public enum PhraseDecision: Equatable {
        case keepLocal
        case importFile(URL)
        case conflict
    }

    public static func phraseDecision(local: URL, remote: [URL]) -> PhraseDecision {
        let files = FileManager.default
        let hasLocal = files.fileExists(atPath: local.path)
        let baseline = hasLocal ? local : remote.first
        if let baseline, remote.contains(where: { !files.contentsEqual(atPath: $0.path, andPath: baseline.path) }) {
            return .conflict
        }
        if !hasLocal, let first = remote.first { return .importFile(first) }
        return .keepLocal
    }

    public static func isSafeRelativePath(_ path: String, maxComponents: Int? = nil, allowHidden: Bool = false) -> Bool {
        guard !path.isEmpty, path.utf8.count <= 256, !path.contains("\\"),
              !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return false }
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !components.isEmpty else { return false }
        if let maxComponents, components.count > maxComponents { return false }
        return components.allSatisfy { component in
            !component.isEmpty && component != "." && component != ".." && (allowHidden || !component.hasPrefix("."))
        }
    }

    public static func isInstallationID(_ value: String) -> Bool {
        isSafeRelativePath(value, maxComponents: 1, allowHidden: false)
    }
}
