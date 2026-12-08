import Foundation
import SwiftUI
import UIKit
import Testing
import RimeEngine
@testable import KeyboardUI

@MainActor
struct KeyboardPanelRenderingTests {
    @Test("输入键盘在深浅主题下保持固定高度", arguments: [false, true])
    func renderKeyboard(dark: Bool) {
        let content = KeyboardView(rimeContext: .shared, session: KeyboardSessionModel(), onCommand: { _ in })
            .preferredColorScheme(dark ? .dark : .light)
        let hosting = UIHostingController(rootView: content)
        let size = hosting.sizeThatFits(in: CGSize(width: 402, height: 266))
        #expect(size == CGSize(width: 402, height: 266))
    }
}
