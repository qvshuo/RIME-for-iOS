import UIKit
import Testing
@testable import RimeEngine
@testable import KeyboardUI

@MainActor
struct MarkedTextWriterTests {
    @Test("提交组合和后续字符时保留周围文本与正确光标", arguments: [false, true])
    func replaceMarkedText(keepsCursorAtStart: Bool) {
        for text in ["A1", "A！", "ABC123", "你好。"] {
            let proxy = TextViewProxy()
            proxy.keepsCursorAtMarkedStart = keepsCursorAtStart
            proxy.textView.text = "前🙂后"
            proxy.textView.selectedRange = NSRange(location: 3, length: 0)
            proxy.setMarkedText("ABC", selectedRange: NSRange(location: 3, length: 0))
            let session = MarkedTextSession()
            MarkedTextWriter.commit(text, replacingMarkedText: true, to: proxy)
            session.clearTracking()
            #expect(session.displayedPreedit.isEmpty)
            #expect(proxy.textView.text == "前🙂" + text + "后")
            #expect(proxy.textView.markedTextRange == nil)
            #expect(proxy.textView.selectedRange == NSRange(location: 3 + text.utf16.count, length: 0))
            #expect(proxy.insertions == [text])
        }
    }

    @Test("MarkedTextSession 同步和提交后准确追踪与清理 preedit")
    func sessionTracksAndClearsPreedit() {
        let engine = RimeContext.shared
        let proxy = TextViewProxy()
        proxy.keepsCursorAtMarkedStart = true
        let session = MarkedTextSession()

        engine.lock.withLock {
            engine.setContext(candidates: ["nihao"], preedit: "ni hao", highlighted: 0)
        }
        #expect(!session.sync(from: engine, to: proxy))
        #expect(session.displayedPreedit == "ni hao")
        #expect(proxy.textView.markedTextRange != nil)

        session.commit("你好", to: proxy)
        #expect(session.displayedPreedit.isEmpty)
        #expect(proxy.textView.markedTextRange == nil)
        #expect(proxy.textView.text == "你好")

        engine.lock.withLock {
            engine.setContext(candidates: [], preedit: "", highlighted: 0)
        }
        #expect(!session.sync(from: engine, to: proxy))
    }
}
