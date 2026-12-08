import SwiftUI

struct SyncSettingsView: View {
    private enum Field: Hashable { case server, username, password, path, device }
    @State private var store = SyncStore()
    @State private var confirmDelete = false
    @State private var confirmAbandon = false
    @FocusState private var editing: Field?

    var body: some View {
        Form {
            Section {
                field("服务器", text: $store.draft.server, field: .server, prompt: "https://example.com/dav",
                      keyboard: .URL, submitLabel: .next) { editing = .username }
                field("用户名", text: $store.draft.username, field: .username, prompt: "必填",
                      submitLabel: .next) { editing = .password }
                LabeledContent("密码") {
                    SecureField("密码", text: $store.draft.password, prompt: Text(store.saved == nil ? "必填" : "已保存"))
                        .focused($editing, equals: .password)
                        .textContentType(.password)
                        .submitLabel(.next)
                        .onSubmit { editing = .path }
                        .multilineTextAlignment(.trailing)
                }
                field("同步目录", text: $store.draft.path, field: .path, prompt: "Rime_Sync",
                      submitLabel: .next) { editing = .device }
                field("设备标识", text: $store.draft.device, field: .device, prompt: "iPhone",
                      submitLabel: .done) { editing = nil }
                Button {
                    editing = nil
                    store.saveConfiguration()
                } label: {
                    HStack {
                        Text("保存")
                        if store.isValidating {
                            Spacer()
                            ProgressView().controlSize(.small).accessibilityHidden(true)
                        }
                    }
                }
                .disabled(!store.hasUnsavedChanges)
            } header: {
                Text("WebDAV")
            } footer: {
                if let message = store.configurationMessage {
                    FeedbackFooterText(message: message)
                }
            }
            .disabled(store.isBusy)

            Section {
                Group {
                    if let pending = store.pending {
                        LabeledContent("上次同步未完成") {
                            Text(pendingStageText(pending.stage))
                                .foregroundStyle(.orange)
                        }
                        switch pending.stage {
                        case .readyToUpload:
                            Button {
                                store.retryUpload()
                            } label: {
                                syncButtonLabel("继续上传")
                            }
                            .disabled(!pending.matches(store.saved))
                        case .awaitingMerge:
                            Button {
                                editing = nil
                                store.queryPendingStatus()
                            } label: {
                                syncButtonLabel("检查同步状态")
                            }
                        }
                        Button("放弃未完成的同步", role: .destructive) { confirmAbandon = true }
                    } else {
                        Button {
                            editing = nil
                            store.startSync()
                        } label: {
                            syncButtonLabel("立即同步")
                        }
                        .disabled(store.saved == nil)
                    }
                }
                .disabled(store.isBusy)
            } header: {
                Text("同步")
            } footer: {
                if let prompt = store.session.prompt {
                    ManagementStatus(session: store.session, prompt: prompt)
                } else if let activity = store.session.activeActivity {
                    FeedbackFooterText(message: FeedbackMessage(activity, tone: .info))
                } else if let message = store.syncMessage {
                    FeedbackFooterText(message: message)
                }
            }

            if store.saved != nil {
                Section {
                    Button("移除配置", role: .destructive) { confirmDelete = true }
                        .disabled(store.pending != nil || store.isBusy)
                }
            }
        }
        .navigationTitle("同步")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(store.session.isBusy ? .never : .interactively)
        .modifier(ManagementConnection(session: store.session))
        .task { store.load() }
        .onDisappear { store.cancelOngoingWork() }
        .confirmationDialog("移除 WebDAV 配置？", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("移除", role: .destructive) { store.deleteConfiguration() }
        }
        .confirmationDialog("放弃未完成的同步？", isPresented: $confirmAbandon, titleVisibility: .visible) {
            Button("放弃", role: .destructive) { store.abandonPendingSync() }
        } message: {
            Text("本机已合并的词库不会被撤销。")
        }
    }

    private func pendingStageText(_ stage: PendingSync.Stage) -> String {
        switch stage {
        case .awaitingMerge: "等待确认合并结果"
        case .readyToUpload: "等待上传"
        }
    }

    private func syncButtonLabel(_ title: LocalizedStringKey) -> some View {
        HStack {
            Text(title)
            if store.isTransferring || store.session.activeActivity != nil {
                Spacer()
                ProgressView().controlSize(.small).accessibilityHidden(true)
            }
        }
    }

    private func field(_ title: LocalizedStringKey, text: Binding<String>, field: Field, prompt: String,
                       keyboard: UIKeyboardType = .default, submitLabel: SubmitLabel,
                       onSubmit: @escaping () -> Void) -> some View {
        LabeledContent(title) {
            TextField(title, text: text, prompt: Text(verbatim: prompt))
                .focused($editing, equals: field)
                .textContentType(field == .server ? .URL : field == .username ? .username : nil)
                .keyboardType(keyboard)
                .submitLabel(submitLabel)
                .onSubmit(onSubmit)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .multilineTextAlignment(.trailing)
        }
    }
}
