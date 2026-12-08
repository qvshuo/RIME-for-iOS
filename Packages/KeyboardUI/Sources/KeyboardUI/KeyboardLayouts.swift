import Foundation

enum KeyboardLayouts {
    static func descriptor(for layout: KeyboardLayout, language: InputLanguage) -> LayoutDescriptor {
        switch layout {
        case .qwerty: qwerty
        case .numbers: language == .chinese ? numbersZH : numbersEN
        case .symbols: language == .chinese ? symbolsZH : symbolsEN
        }
    }

    private static func chars(_ values: [String]) -> [KeyDescriptor] {
        values.map { KeyDescriptor(label: $0, action: .character($0)) }
    }

    private static func bottomRow(leftLabel: String, leftAction: KeyCapAction) -> RowDescriptor {
        RowDescriptor(keys: [
            KeyDescriptor(label: leftLabel, action: leftAction, fixedWidth: 67.5),
            KeyDescriptor(label: "", action: .space, width: 5.0),
            KeyDescriptor(label: "中", action: .toggleLanguage, fixedWidth: 45),
            KeyDescriptor(label: "⏎", action: .return, width: 1.5),
        ])
    }

    private static let qwerty = LayoutDescriptor(rows: [
        RowDescriptor(keys: chars(["q", "w", "e", "r", "t", "y", "u", "i", "o", "p"])),
        RowDescriptor(keys: chars(["a", "s", "d", "f", "g", "h", "j", "k", "l"])),
        RowDescriptor(keys:
            [KeyDescriptor(label: "⇧", action: .shift, fixedWidth: 48)]
            + chars(["z", "x", "c", "v", "b", "n", "m"])
            + [KeyDescriptor(label: "⌫", action: .backspace, fixedWidth: 48)]
        ),
        bottomRow(leftLabel: "123", leftAction: .numbers),
    ])

    private static let numbersZH = LayoutDescriptor(rows: [
        RowDescriptor(keys: chars(["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"])),
        RowDescriptor(keys: chars(["-", "/", "：", "；", "（", "）", "¥", "@", "“", "”"])),
        RowDescriptor(keys:
            [KeyDescriptor(label: "#+=", action: .symbols, fixedWidth: 48)]
            + chars(["。", "，", "、", "？", "！", "."])
            + [KeyDescriptor(label: "⌫", action: .backspace, fixedWidth: 48)]
        ),
        bottomRow(leftLabel: "ABC", leftAction: .letters),
    ])

    private static let numbersEN = LayoutDescriptor(rows: [
        RowDescriptor(keys: chars(["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"])),
        RowDescriptor(keys: chars(["-", "/", ":", ";", "(", ")", "$", "&", "@", "\""])),
        RowDescriptor(keys:
            [KeyDescriptor(label: "#+=", action: .symbols, fixedWidth: 48)]
            + chars([".", ",", "?", "!", "'"])
            + [KeyDescriptor(label: "⌫", action: .backspace, fixedWidth: 48)]
        ),
        bottomRow(leftLabel: "ABC", leftAction: .letters),
    ])

    private static let symbolsZH = LayoutDescriptor(rows: [
        RowDescriptor(keys: chars(["「", "」", "｛", "｝", "#", "%", "^", "*", "+", "="])),
        RowDescriptor(keys: chars(["_", "—", "\\", "｜", "～", "《", "》", "$", "&", "·"])),
        RowDescriptor(keys:
            [KeyDescriptor(label: "123", action: .numbers, fixedWidth: 48)]
            + chars(["…", "，", "？", "！", "‘", "’"])
            + [KeyDescriptor(label: "⌫", action: .backspace, fixedWidth: 48)]
        ),
        bottomRow(leftLabel: "ABC", leftAction: .letters),
    ])

    private static let symbolsEN = LayoutDescriptor(rows: [
        RowDescriptor(keys: chars(["[", "]", "{", "}", "#", "%", "^", "*", "+", "="])),
        RowDescriptor(keys: chars(["_", "\\", "|", "~", "<", ">", "€", "£", "¥", "•"])),
        RowDescriptor(keys:
            [KeyDescriptor(label: "123", action: .numbers, fixedWidth: 48)]
            + chars([".", ",", "?", "!", "'"])
            + [KeyDescriptor(label: "⌫", action: .backspace, fixedWidth: 48)]
        ),
        bottomRow(leftLabel: "ABC", leftAction: .letters),
    ])
}
