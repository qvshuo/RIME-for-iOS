import Foundation
import Observation
import UIKit
import RimeEngine

private struct CachedRowsKey: Equatable {
    let layout: KeyboardLayout
    let language: InputLanguage
    let shift: ShiftState
}

private struct CachedRowLayoutKey: Hashable {
    let layout: KeyboardLayout
    let language: InputLanguage
    let rowIndex: Int
    let totalWidth: CGFloat
    let returnLabel: String
}

@MainActor
@Observable
public final class KeyboardSessionModel {
    public var currentLayout: KeyboardLayout = .qwerty
    public var shiftState: ShiftState = .lowercase
    public var inputLanguage: InputLanguage = .chinese
    public var candidatesExpanded = false
    public var keyboardType: UIKeyboardType = .default
    public var returnKeyType: UIReturnKeyType = .default
    public var hasInputText = false
    public var isVisible = true

    private let isMaintenanceRunning: @MainActor () -> Bool
    public var isMaintenanceActive: Bool { isMaintenanceRunning() }

    @ObservationIgnored private var cachedRows: [RowDescriptor] = []
    @ObservationIgnored private var cachedRowsKey: CachedRowsKey?
    @ObservationIgnored private var cachedRowLayouts: [CachedRowLayoutKey: RowLayout] = [:]
    @ObservationIgnored private var startsLiteralComposition = false
    @ObservationIgnored private var lastShiftTap = Date.distantPast
    private static let doubleTapInterval: TimeInterval = 0.35

    @ObservationIgnored var now: () -> Date = Date.init

    private static let autoReturnSymbols: Set<String> = [
        "（", "）", "@", "“", "”", "。", "，", "、", "？", "！",
        "【", "】", "｛", "｝", "#", "%", "^", "*", "+", "=",
        "_", "\\", "|", "｜", "《", "》", "&", "·"
    ]

    public init(isMaintenanceRunning: @escaping @MainActor () -> Bool = { false }) {
        self.isMaintenanceRunning = isMaintenanceRunning
    }

    public nonisolated static func effectiveReturnLabel(hasPreedit: Bool, hostLabel: String) -> String {
        hasPreedit ? "⏎" : hostLabel
    }

    public var currentRows: [RowDescriptor] {
        let key = CachedRowsKey(layout: currentLayout, language: inputLanguage, shift: shiftState)
        if let cachedRowsKey, cachedRowsKey == key {
            return cachedRows
        }
        let descriptor = KeyboardLayouts.descriptor(for: currentLayout, language: inputLanguage)
        let rows = descriptor.rows.map { row in
            RowDescriptor(
                keys: row.keys.map(localizedDescriptor),
                leadingPadding: row.leadingPadding
            )
        }
        cachedRows = rows
        cachedRowsKey = key
        return rows
    }

    func rowLayout(
        for row: RowDescriptor,
        at rowIndex: Int,
        totalWidth: CGFloat,
        theme: Theme,
        effectiveReturnLabel: String?
    ) -> RowLayout {
        let key = CachedRowLayoutKey(
            layout: currentLayout,
            language: inputLanguage,
            rowIndex: rowIndex,
            totalWidth: totalWidth,
            returnLabel: effectiveReturnLabel ?? ""
        )
        if let cached = cachedRowLayouts[key] {
            return cached
        }
        if cachedRowLayouts.count >= 64 {
            cachedRowLayouts.removeAll(keepingCapacity: true)
        }
        let computed = RowLayoutMath.layout(
            keys: row.keys,
            totalWidth: totalWidth,
            sideInset: row.leadingPadding,
            keyboardLeading: theme.keyboardPadding.leading,
            keyboardTrailing: theme.keyboardPadding.trailing,
            keySpacing: theme.keySpacing,
            keyHeight: theme.keyHeight,
            minSpaceWidth: theme.keyHeight * 2.0,
            returnLabelWidth: effectiveReturnLabel.map {
                ReturnLabelWidth.measure($0, fontSize: theme.specialKeyFontSize)
            } ?? 0
        )
        cachedRowLayouts[key] = computed
        return computed
    }

    public func handle(_ action: KeyCapAction, rimeContext: RimeContext? = nil) -> InputCommand? {
        switch action {
        case .numbers:
            currentLayout = .numbers
            if shiftState == .uppercaseOnce { shiftState = .lowercase }
            return nil
        case .symbols:
            currentLayout = .symbols
            if shiftState == .uppercaseOnce { shiftState = .lowercase }
            return nil
        case .letters:
            currentLayout = .qwerty
            return nil
        case .shift:
            handleShiftTap()
            startsLiteralComposition = shiftState != .lowercase
            return nil
        case .toggleLanguage:
            startsLiteralComposition = false
            inputLanguage = inputLanguage == .chinese ? .english : .chinese
            shiftState = inputLanguage == .english ? .uppercaseOnce : .lowercase
            return .languageChanged(inputLanguage)
        case .space:
            return .space(inputLanguage)
        case .backspace:
            return .backspace
        case .return:
            return .return
        case .character(let char):
            let result = shiftedCharacter(char)
            let composing = usesLiteralComposition(in: rimeContext)
            startsLiteralComposition = false
            if shiftState == .uppercaseOnce { shiftState = .lowercase }
            let command: InputCommand = composing
                ? .literalComposition(result)
                : currentLayout == .qwerty ? .rimeCharacter(result) : .directText(result)
            if currentLayout != .qwerty, Self.autoReturnSymbols.contains(result) {
                currentLayout = .qwerty
            }
            return command
        }
    }

    private func usesLiteralComposition(in engine: RimeContext?) -> Bool {
        guard let engine else { return false }
        return startsLiteralComposition || shiftState == .uppercaseLocked || engine.isLiteralComposition
    }

    @discardableResult
    public func handleKeyboardTypeChange(_ type: UIKeyboardType) -> Bool {
        guard type != keyboardType else { return false }
        startsLiteralComposition = false
        candidatesExpanded = false
        keyboardType = type
        inputLanguage = type == .asciiCapable ? .english : .chinese
        shiftState = type == .asciiCapable ? .uppercaseOnce : .lowercase
        if currentLayout != .qwerty { currentLayout = .qwerty }
        return true
    }

    public func handleReturnKeyType(_ type: UIReturnKeyType) {
        guard type != returnKeyType else { return }
        returnKeyType = type
    }

    public func resetForDocumentChange() {
        startsLiteralComposition = false
        candidatesExpanded = false
    }

    public var returnKeyLabel: String {
        switch returnKeyType {
        case .go: return "前往"
        case .join: return "加入"
        case .next: return "下一步"
        case .route: return "路线"
        case .search, .google, .yahoo: return "搜索"
        case .send: return "发送"
        case .done: return "完成"
        case .emergencyCall: return "紧急呼叫"
        case .continue: return "继续"
        default: return "换行"
        }
    }

    private func localizedDescriptor(_ key: KeyDescriptor) -> KeyDescriptor {
        switch key.action {
        case .toggleLanguage:
            return key.with(label: inputLanguage == .chinese ? "中" : "英")
        case .letters:
            return key.with(label: inputLanguage == .chinese ? "拼音" : "ABC")
        case .character(let character):
            return key.with(label: shiftedCharacter(character))
        default:
            return key
        }
    }

    private func shiftedCharacter(_ character: String) -> String {
        guard currentLayout == .qwerty,
              character.count == 1,
              shiftState != .lowercase else { return character }
        return character.uppercased()
    }

    private func handleShiftTap() {
        let now = self.now()
        let isDoubleTap = now.timeIntervalSince(lastShiftTap) < Self.doubleTapInterval
        lastShiftTap = now
        if isDoubleTap, shiftState != .uppercaseLocked {
            shiftState = .uppercaseLocked
            return
        }
        switch shiftState {
        case .lowercase: shiftState = .uppercaseOnce
        case .uppercaseOnce, .uppercaseLocked: shiftState = .lowercase
        }
    }
}
