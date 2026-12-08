import SwiftUI
import UIKit

struct ManagementStatus: View {
    let session: ManagementSession
    let prompt: ManagementSession.Prompt

    var body: some View {
        Group {
            switch prompt {
            case .awaitingSwitch:
                HStack(alignment: .center, spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityHidden(true)
                    Text("请轻点地球键切换至 RIME for iOS")
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("management-status")
                    Spacer(minLength: 8)
                    Button("取消") { session.finish() }
                        .fixedSize()
                }
            case .permissionDenied:
                VStack(alignment: .leading, spacing: 6) {
                    Text("需要开启「允许完全访问」以继续。")
                        .foregroundStyle(.orange)
                        .accessibilityIdentifier("management-status")
                    Button("前往键盘设置", action: KeyboardExtensionInfo.openKeyboardSettings)
                }
            case .timedOut:
                VStack(alignment: .leading, spacing: 6) {
                    Text("未能连接到 RIME 键盘。")
                        .foregroundStyle(.orange)
                        .accessibilityIdentifier("management-status")
                    Button("重试", action: session.retry)
                }
            case .error(let text):
                Text(text)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("management-status")
            }
        }
        .font(.footnote)
        .buttonStyle(.borderless)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ManagementConnection: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    let session: ManagementSession

    func body(content: Content) -> some View {
        content
            .background(alignment: .topLeading) {
                if let invitation = session.invitation {
                    ManagementField(invitation: invitation, receive: session.receiveFieldReply)
                        .frame(width: 1, height: 1)
                        .accessibilityHidden(true)
                        .id(invitation)
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background {
                    session.finish(session.isBusy ? "操作已取消。" : nil)
                }
            }
            .onDisappear { session.finish() }
    }
}

private struct ManagementField: UIViewRepresentable {
    let invitation: String
    let receive: (String) -> Void

    func makeUIView(context: Context) -> Field {
        let field = Field()
        field.text = invitation
        field.textColor = .clear
        field.tintColor = .clear
        field.keyboardType = .default
        field.returnKeyType = .continue
        field.autocorrectionType = .no
        field.spellCheckingType = .no
        field.autocapitalizationType = .none
        field.smartQuotesType = .no
        field.smartDashesType = .no
        field.smartInsertDeleteType = .no
        field.inlinePredictionType = .no
        field.inputAssistantItem.leadingBarButtonGroups = []
        field.inputAssistantItem.trailingBarButtonGroups = []
        field.delegate = field
        field.receive = receive
        return field
    }

    func updateUIView(_ uiView: Field, context: Context) {}

    static func dismantleUIView(_ uiView: Field, coordinator: ()) {
        uiView.resignFirstResponder()
    }

    final class Field: UITextField, UITextFieldDelegate {
        var receive: ((String) -> Void)?

        override var textInputContextIdentifier: String? { "RIMEForiOS.Management" }

        override var textInputMode: UITextInputMode? {
            KeyboardExtensionInfo.activeInputMode ?? super.textInputMode
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            Task { @MainActor [weak self] in
                guard let self, self.window != nil, self.becomeFirstResponder() else { return }
                self.selectedTextRange = self.textRange(from: self.beginningOfDocument, to: self.endOfDocument)
            }
        }

        func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
            if text.map({ ManagementAccess.deniedReply(to: $0) == string }) == true {
                Task { @MainActor [weak self] in self?.receive?(string) }
            }
            return false
        }
    }
}
