public enum KeyboardLayout: String, Sendable, CaseIterable {
    case qwerty
    case numbers
    case symbols
}

public enum ShiftState: Equatable, Sendable {
    case lowercase
    case uppercaseOnce
    case uppercaseLocked
}

public enum InputLanguage: Equatable, Sendable {
    case chinese
    case english
}

public enum KeyCapAction: Sendable, Equatable {
    case character(String)
    case backspace
    case space
    case `return`
    case shift
    case numbers
    case letters
    case symbols
    case toggleLanguage

    var isReturn: Bool { self == .return }
    var isSpace: Bool { self == .space }
    var isShift: Bool { self == .shift }
    var isBackspace: Bool { self == .backspace }
    var isToggle: Bool { self == .numbers || self == .symbols }
    var isCharacter: Bool {
        if case .character = self { return true }
        return false
    }
}

public enum InputCommand: Sendable, Equatable {
    case rimeCharacter(String)
    case literalComposition(String)
    case directText(String)
    case backspace
    case space(InputLanguage)
    case `return`
    case selectCandidate(Int)
    case languageChanged(InputLanguage)
}
