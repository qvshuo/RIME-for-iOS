import Testing
import SwiftUI
import UIKit
@testable import KeyboardUI

struct ThemeTests {
    @Test("键帽按压统一着色且与常态可区分，确认键保持主题蓝")
    func keyFillStates() {
        for theme in [Theme.light, .dark] {
            for (style, normal) in [(KeyStyle.normal, theme.keyBackground), (.confirm, Theme.confirmKeyColor)] {
                #expect(theme.fillColor(style: style, isPressed: false) == normal)
                #expect(theme.fillColor(style: style, isPressed: true) == theme.pressedKeyBackground)
                #expect(Theme.rgba(normal) != Theme.rgba(theme.pressedKeyBackground))
            }
        }
        #expect(Theme.confirmKeyColor == Color(hex: 0x007AFF))
    }

    @Test("浅色键帽不透明，深色叠加后达到预定对比")
    func themeContrast() {
        #expect(Theme.light.keyBackground == Color(hex: 0xFFFFFF))
        #expect(Theme.light.pressedKeyBackground == Color(hex: 0xE6E8EC))
        #expect(Theme.light.keyForeground == Color(hex: 0x000000))
        #expect(Theme.light.candidateSelectionFill == Color(hex: 0xFFFFFF))
        for (color, targetHex) in [(Theme.dark.keyBackground, UInt32(0x585858)), (Theme.dark.pressedKeyBackground, 0x6E6E6E), (Theme.dark.candidateSelectionFill, 0x5A5A5A)] {
            #expect(Theme.rgba(color).a < 1)
            let blended = Theme.blended(color)
            let target = Theme.rgba(Color(hex: targetHex))
            #expect(abs(blended.r - target.r) < 0.02)
            #expect(abs(blended.g - target.g) < 0.02)
            #expect(abs(blended.b - target.b) < 0.02)
        }
    }
}

private extension Theme {
    nonisolated static func blended(
        _ color: Color,
        over backdrop: CGFloat = darkBackdrop
    ) -> (r: CGFloat, g: CGFloat, b: CGFloat) {
        let c = rgba(color)
        return (
            c.r * c.a + backdrop * (1 - c.a),
            c.g * c.a + backdrop * (1 - c.a),
            c.b * c.a + backdrop * (1 - c.a)
        )
    }

    nonisolated static func rgba(_ color: Color) -> (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat) {
        let ui = UIColor(color)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return (r, g, b, a)
    }
}
