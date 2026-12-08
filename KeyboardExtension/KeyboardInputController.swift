import UIKit
import SwiftUI
import RimeEngine
import KeyboardUI

final class KeyboardInputController: UIInputViewController {
    private let rimeContext = RimeContext.shared
    private let session = KeyboardSessionModel(isMaintenanceRunning: { ExtensionMaintenance.shared.isRunning })
    private let markedText = MarkedTextSession()
    private let management = KeyboardManagement()
    private let controllerID = UUID()
    private var documentID: UUID?
    private var needsDocumentReset = false
    private var hostingController: UIHostingController<ManagedKeyboardView>?
    private var doubleSpaceTracker = DoubleSpaceTracker(interval: 0.35)

    deinit {
        KeyboardDiagnostics.shared.endSession(controllerID.uuidString)
        let rime = rimeContext
        let owner = controllerID
        ExtensionMaintenance.queue.async { rime.releaseSession(owner) }
    }

    override func loadView() {
        let inputView = UIInputView(frame: .zero, inputViewStyle: .keyboard)
        inputView.allowsSelfSizing = true
        view = inputView
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        rimeContext.claimSession(controllerID)
        KeyboardDiagnostics.shared.beginSession(controllerID.uuidString)
        rimeContext.log("Keyboard: viewDidLoad")
        startEngineIfNeeded()

        let hostingController = UIHostingController(rootView: makeKeyboardView())
        hostingController.sizingOptions = .intrinsicContentSize
        hostingController.view.translatesAutoresizingMaskIntoConstraints = false
        hostingController.view.backgroundColor = .clear
        view.backgroundColor = .clear
        self.hostingController = hostingController
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        refreshHostContext()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        session.isVisible = true
        doubleSpaceTracker.reset()
        KeyboardDiagnostics.shared.record("键盘显示")
        management.refreshDictionaryStatus()
        refreshHostContext(activating: true)
        startEngineIfNeeded()

        guard let hostingController, hostingController.view.superview == nil else { return }
        addChild(hostingController)
        view.addSubview(hostingController.view)
        NSLayoutConstraint.activate([
            hostingController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hostingController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            hostingController.view.topAnchor.constraint(equalTo: view.topAnchor),
            hostingController.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        hostingController.didMove(toParent: self)

        view.window?.gestureRecognizers?.forEach { recognizer in
            let className = String(describing: type(of: recognizer))
            if !className.contains("System") {
                recognizer.delaysTouchesBegan = false
            }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        session.isVisible = false
        session.resetForDocumentChange()
        management.stop()
        KeyboardDiagnostics.shared.record("键盘隐藏")
        doubleSpaceTracker.reset()
    }

    private func refreshHostContext(activating: Bool = false) {
        if session.isVisible {
            management.update(proxy: textDocumentProxy, fullAccess: hasFullAccess)
        }
        guard !management.isManaging else { return }
        refreshDocumentState(activating: activating)
        let hasText = hasText(in: textDocumentProxy)
        if session.hasInputText != hasText { session.hasInputText = hasText }
        session.handleReturnKeyType(textDocumentProxy.returnKeyType ?? .default)
        let keyboardType = textDocumentProxy.keyboardType ?? .default
        if session.handleKeyboardTypeChange(keyboardType) || activating, !session.isMaintenanceActive {
            rimeContext.setAsciiMode(session.inputLanguage == .english)
        }
    }

    private static let documentIDSelector = NSSelectorFromString("documentIdentifier")

    private func refreshDocumentState(activating: Bool = false) {
        let proxy = textDocumentProxy as? NSObject
        let current = proxy?.responds(to: Self.documentIDSelector) == true
            ? proxy?.perform(Self.documentIDSelector)?.takeUnretainedValue() as? UUID
            : nil
        if documentID != current || (activating && current == nil) {
            needsDocumentReset = true
            session.resetForDocumentChange()
            markedText.clearTracking()
            doubleSpaceTracker.reset()
        }
        documentID = current
        if needsDocumentReset, !session.isMaintenanceActive {
            rimeContext.reset()
            needsDocumentReset = false
        }
    }

    private func hasText(in proxy: UITextDocumentProxy) -> Bool {
        if proxy.hasText { return true }
        return !(proxy.documentContextBeforeInput?.isEmpty ?? true)
            || !(proxy.documentContextAfterInput?.isEmpty ?? true)
            || !(proxy.selectedText?.isEmpty ?? true)
    }

    private func startEngineIfNeeded() {
        Task {
            guard !session.isMaintenanceActive, !management.isManaging, management.dictionaryInstalled else { return }
            await rimeContext.start()
        }
    }

    private func makeKeyboardView() -> ManagedKeyboardView {
        ManagedKeyboardView(
            keyboard: KeyboardView(
                rimeContext: rimeContext,
                session: session,
                onCommand: { [weak self] in self?.handleCommand($0) }
            ),
            management: management,
            switchKeyboard: needsInputModeSwitchKey ? { [weak self] in self?.advanceToNextInputMode() } : nil
        )
    }

    private func handleCommand(_ command: InputCommand) {
        guard session.isVisible, !session.isMaintenanceActive, !management.isManaging, management.dictionaryInstalled else { return }
        refreshDocumentState()

        var handled = false
        var preeditBefore = ""

        switch command {
        case .rimeCharacter(let char):
            doubleSpaceTracker.reset()
            let keyCode = rimeKeyCode(forCharacter: char) ?? 0
            handled = rimeContext.processKey(keyCode)
            if !handled && rimeContext.preedit.isEmpty {
                insertToProxy(char)
                markedText.clearTracking()
            }
        case .literalComposition(let text):
            doubleSpaceTracker.reset()
            handled = rimeContext.appendLiteralInput(text)
        case .directText(let text):
            doubleSpaceTracker.reset()
            if !rimeContext.preedit.isEmpty {
                markedText.finishComposition(appending: text, from: rimeContext, to: textDocumentProxy)
                session.hasInputText = true
                return
            }
            insertToProxy(text)
            return
        case .backspace:
            doubleSpaceTracker.reset()
            if rimeContext.preedit.isEmpty {
                textDocumentProxy.deleteBackward()
                markedText.clearTracking()
            } else {
                handled = rimeContext.processKey(XK_BackSpace)
                if !handled {
                    textDocumentProxy.deleteBackward()
                    markedText.clearTracking()
                }
            }
        case .space(let language):
            let period = language == .chinese ? "。" : "."
            if rimeContext.preedit.isEmpty {
                insertSpace(period: period)
                return
            }
            handled = rimeContext.processKey(XK_space)
            if !handled {
                insertSpace(period: period)
                return
            }
            doubleSpaceTracker.reset()
        case .return:
            doubleSpaceTracker.reset()
            if rimeContext.preedit.isEmpty {
                insertToProxy("\n")
                return
            }
            preeditBefore = rimeContext.preedit
            handled = rimeContext.processKey(XK_Return)
        case .selectCandidate(let index):
            doubleSpaceTracker.reset()
            rimeContext.selectCandidate(at: index)
            handled = true
        case .languageChanged(let language):
            doubleSpaceTracker.reset()
            if !rimeContext.preedit.isEmpty {
                markedText.finishComposition(from: rimeContext, to: textDocumentProxy)
                session.hasInputText = true
            }
            rimeContext.setAsciiMode(language == .english)
            return
        }

        if handled, markedText.sync(from: rimeContext, to: textDocumentProxy) {
            session.hasInputText = true
        }

        if case .return = command,
           !preeditBefore.isEmpty,
           rimeContext.preedit == preeditBefore {
            markedText.commit(preeditBefore, to: textDocumentProxy)
            session.hasInputText = true
            rimeContext.reset()
        }
    }

    private func insertSpace(period: String) {
        if doubleSpaceTracker.consumeDoubleTap() {
            textDocumentProxy.deleteBackward()
            insertToProxy(period)
        } else {
            insertToProxy(" ")
            doubleSpaceTracker.recordTap()
        }
    }

    private func insertToProxy(_ text: String) {
        textDocumentProxy.insertText(text)
        session.hasInputText = true
    }
}

private struct DoubleSpaceTracker {
    private var lastTap = Date.distantPast
    private let interval: TimeInterval

    init(interval: TimeInterval) {
        self.interval = interval
    }

    mutating func consumeDoubleTap(_ now: Date = Date()) -> Bool {
        guard now.timeIntervalSince(lastTap) < interval else { return false }
        lastTap = .distantPast
        return true
    }

    mutating func recordTap(_ now: Date = Date()) {
        lastTap = now
    }

    mutating func reset() {
        lastTap = .distantPast
    }
}
