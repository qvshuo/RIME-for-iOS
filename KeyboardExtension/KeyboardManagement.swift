import Foundation
import Network
import Observation
import RimeEngine
import KeyboardUI
import SwiftUI
import UIKit

@MainActor
@Observable
final class KeyboardManagement {
    private var invitation: ManagementInvitation?
    var dictionaryInstalled = RimePaths.sharedSupportDirectory != nil
    @ObservationIgnored private var connection: NWConnection?
    @ObservationIgnored private var work: Task<Void, Never>?

    var isManaging: Bool { invitation != nil }

    func refreshDictionaryStatus() {
        let installed = RimePaths.sharedSupportDirectory != nil
        if dictionaryInstalled != installed {
            dictionaryInstalled = installed
        }
    }

    func update(proxy: UITextDocumentProxy, fullAccess: Bool) {
        guard proxy.returnKeyType == .continue, proxy.keyboardType == .default else { stop(); return }
        let text = (proxy.documentContextBeforeInput ?? "") + (proxy.selectedText ?? "")
            + (proxy.documentContextAfterInput ?? "")
        guard let next = ManagementInvitation.verified(text, key: ManagementIdentity.key) else { stop(); return }
        guard invitation != next else { return }
        stop()
        invitation = next
        guard fullAccess else {
            KeyboardDiagnostics.shared.record("管理连接被拒绝：未开启「允许完全访问」")
            proxy.insertText(ManagementAccess.deniedReply(to: text))
            return
        }
        let connection = NWConnection(host: ManagementWire.address, port: next.port, using: .tcp)
        self.connection = connection
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            Task { @MainActor in
                guard let self, let connection, self.connection === connection else { return }
                switch state {
                case .ready:
                    self.work = Task {
                        do {
                            try await ManagementWire.sendBytes(next.proof(for: .keyboard, key: ManagementIdentity.key),
                                                               on: connection)
                            let proof = try await ManagementWire.read(32, on: connection)
                            guard next.accepts(proof, from: .app, key: ManagementIdentity.key) else {
                                connection.cancel()
                                return
                            }
                            KeyboardDiagnostics.shared.record("管理连接已建立")
                            let request = try await ManagementWire.receive(ManagementRequest.self, on: connection)
                            try Task.checkCancellation()
                            let outcome = await self.handle(request, on: connection)
                            try Task.checkCancellation()
                            if case .reply(let reply) = outcome {
                                if case .dictionaryInstalled(let commit) = reply {
                                    self.dictionaryInstalled = commit != nil
                                }
                                try await ManagementWire.send(reply, on: connection)
                            }
                        } catch {
                            connection.cancel()
                        }
                    }
                case .failed, .cancelled:
                    self.connection = nil
                default:
                    break
                }
            }
        }
        connection.start(queue: ManagementWire.queue)
    }

    func stop() {
        work?.cancel()
        connection?.cancel()
        work = nil
        connection = nil
        invitation = nil
    }

    private func handle(_ request: ManagementRequest, on connection: NWConnection) async -> ManagementOutcome {
        let maintenance = ExtensionMaintenance.shared
        do {
            switch request {
            case .dictionaryStatus:
                return await maintenance.dictionaryStatus()
            case .installDictionary(let commit):
                return try await maintenance.installDictionary(commit: commit, on: connection)
            case .logs:
                let data = await Task.detached(priority: .userInitiated) {
                    Data(KeyboardDiagnostics.shared.snapshot().utf8)
                }.value
                return .reply(.logs(data))
            case .syncStatus(let id):
                return try await maintenance.syncStatus(id, on: connection)
            case .sync(let id, let installationID):
                guard RimePaths.sharedSupportDirectory != nil else {
                    return .reply(.error("请先安装词库。"))
                }
                return try await maintenance.runSync(id, installationID: installationID, on: connection)
            }
        } catch {
            KeyboardDiagnostics.shared.record("管理操作失败（错误代码：\((error as NSError).code)）")
            return .reply(.error(error.localizedDescription))
        }
    }
}

struct ManagedKeyboardView: View {
    let keyboard: KeyboardView
    let management: KeyboardManagement
    let switchKeyboard: (() -> Void)?

    var body: some View {
        if management.isManaging {
            Color.clear
                .frame(height: 1)
                .accessibilityHidden(true)
        } else if !management.dictionaryInstalled {
            HStack(spacing: 8) {
                if let switchKeyboard {
                    Button(action: switchKeyboard) {
                        Image(systemName: "globe")
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .foregroundStyle(.primary)
                    .accessibilityLabel("切换键盘")
                }
                Text("请打开 RIME for iOS 安装词库")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .padding(.leading, switchKeyboard != nil ? 4 : 16)
            .padding(.trailing, 16)
            .frame(minHeight: 44)
        } else {
            keyboard
        }
    }
}
