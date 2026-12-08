import UIKit
import RimeEngine

@MainActor
public final class MarkedTextSession {
    public private(set) var displayedPreedit: String = ""

    public init() {}

    public func clearTracking() {
        displayedPreedit = ""
    }

    public func commit(_ text: String, to proxy: any UITextDocumentProxy) {
        MarkedTextWriter.commit(text, replacingMarkedText: !displayedPreedit.isEmpty, to: proxy)
        displayedPreedit = ""
    }

    public func finishComposition(appending suffix: String = "", from engine: RimeContext, to proxy: any UITextDocumentProxy) {
        MarkedTextWriter.finishComposition(
            appending: suffix,
            from: engine,
            replacingMarkedText: !displayedPreedit.isEmpty,
            to: proxy
        )
        displayedPreedit = ""
    }

    public func sync(from engine: RimeContext, to proxy: any UITextDocumentProxy) -> Bool {
        var didCommit = false
        if let commitText = engine.pollCommit(), !commitText.isEmpty {
            commit(commitText, to: proxy)
            didCommit = true
        }
        let preedit = engine.preedit
        if preedit != displayedPreedit {
            if preedit.isEmpty {
                proxy.setMarkedText("", selectedRange: NSRange(location: 0, length: 0))
                proxy.unmarkText()
            } else {
                let end = preedit.utf16.count
                proxy.setMarkedText(preedit, selectedRange: NSRange(location: end, length: 0))
            }
            displayedPreedit = preedit
        }
        return didCommit
    }
}

@MainActor
public enum MarkedTextWriter {
    public static func finishComposition(appending suffix: String = "", from engine: RimeContext,
                                         replacingMarkedText: Bool, to proxy: any UITextDocumentProxy) {
        let preedit = engine.preedit
        let text = engine.commitComposition() ? engine.pollCommit() ?? preedit : preedit
        commit(text + suffix, replacingMarkedText: replacingMarkedText, to: proxy)
        engine.reset()
    }

    public static func commit(_ text: String, replacingMarkedText: Bool, to proxy: any UITextDocumentProxy) {
        if replacingMarkedText {
            proxy.setMarkedText("", selectedRange: NSRange(location: 0, length: 0))
            proxy.unmarkText()
        }
        proxy.insertText(text)
    }
}
