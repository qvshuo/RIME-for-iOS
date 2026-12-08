import SwiftUI
import UIKit

public struct Theme {
    public let keyBackground: Color
    public let pressedKeyBackground: Color
    public let keyForeground: Color
    public let previewBubbleBackground: Color
    public let candidateSelectionFill: Color
    public let candidateDivider: Color

    public let keyCornerRadius: CGFloat = 8.5
    public let keyHeight: CGFloat = 45
    public let keySpacing: CGFloat = 6
    public let rowSpacing: CGFloat = 11
    public let keyboardPadding = EdgeInsets(top: 8, leading: 7, bottom: 5, trailing: 7)
    public let candidateBarHeight: CGFloat = 40
    public let chevronWidth: CGFloat = 46
    public let candidateDividerHeight: CGFloat = 34
    public let candidateCellHeight: CGFloat = 32
    public let candidateSelectionHeight: CGFloat = 34
    public let candidateSelectionHPadding: CGFloat = 8
    public let candidateSelectionCornerRadius: CGFloat = 9
    static let candidateHorizontalPadding: CGFloat = 10
    public let candidateCellFontSize: CGFloat = 19
    public let specialKeyFontSize: CGFloat = 17
    public let previewBubbleWidth: CGFloat = 54
    public let previewBubbleHeight: CGFloat = 56
    public let previewBubbleCornerRadius: CGFloat = 14
    public let previewBubbleOffsetY: CGFloat = -50
    public let previewFontSize: CGFloat = 34
    public let iconFontSize: CGFloat = 19
    public let chevronIconFontSize: CGFloat = 18
    public let font: Font = .system(size: 25)
    public var candidateFont: Font { .system(size: candidateCellFontSize) }

    public var totalHeight: CGFloat {
        candidateBarHeight
            + keyboardPadding.top
            + 4 * keyHeight
            + 3 * rowSpacing
            + keyboardPadding.bottom
    }

    public nonisolated(unsafe) static let light = Theme(
        keyBackground: Color(hex: 0xFFFFFF),
        pressedKeyBackground: Color(hex: 0xE6E8EC),
        keyForeground: Color(hex: 0x000000),
        previewBubbleBackground: Color(hex: 0xFFFFFF),
        candidateSelectionFill: Color(hex: 0xFFFFFF),
        candidateDivider: Color.black.opacity(0.16)
    )

    public nonisolated(unsafe) static let dark = Theme(
        keyBackground: Theme.overlay(target: 0x585858),
        pressedKeyBackground: Theme.overlay(target: 0x6E6E6E),
        keyForeground: Color(hex: 0xFFFFFF),
        previewBubbleBackground: Color(hex: 0x585858),
        candidateSelectionFill: Theme.overlay(target: 0x5A5A5A),
        candidateDivider: Color.white.opacity(0.18)
    )
}

public extension View {
    @ViewBuilder
    func keyBackground(
        isPressed: Bool,
        style: KeyStyle,
        theme: Theme
    ) -> some View {
        self.background(
            RoundedRectangle(cornerRadius: theme.keyCornerRadius, style: .continuous)
                .fill(theme.fillColor(style: style, isPressed: isPressed))
        )
    }

    func floatingShadow() -> some View {
        shadow(color: Color.black.opacity(0.16), radius: 6, y: 2)
    }
}

public extension Theme {
    static let confirmKeyColor = Color(hex: 0x007AFF)
    nonisolated static let darkBackdrop: CGFloat = 43 / 255

    nonisolated static func overlayAlpha(base: UInt32, target: UInt32) -> CGFloat {
        let backdrop = darkBackdrop
        let baseLevel = CGFloat((base >> 8) & 0xFF) / 255
        let targetLevel = CGFloat((target >> 8) & 0xFF) / 255
        guard baseLevel != backdrop else { return 0 }
        return max(0, min(1, (targetLevel - backdrop) / (baseLevel - backdrop)))
    }

    nonisolated static func overlay(base: UInt32 = 0xFFFFFF, target: UInt32) -> Color {
        Color(hex: base).opacity(overlayAlpha(base: base, target: target))
    }

    func fillColor(style: KeyStyle, isPressed: Bool) -> Color {
        if isPressed { return pressedKeyBackground }
        switch style {
        case .confirm: return Theme.confirmKeyColor
        case .normal: return keyBackground
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: 1
        )
    }
}
