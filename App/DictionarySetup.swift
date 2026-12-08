import SwiftUI

struct DictionarySetup: View {
    let store: DictionaryStore
    let keyboardEnabled: Bool

    private var activeProgress: (title: String, symbol: String)? {
        if case .preparing(let progress) = store.state {
            return (progress, "arrow.down.circle")
        }
        if let activity = store.session.activeActivity {
            return (activity, store.isInstalled ? "arrow.clockwise" : "tray.and.arrow.down")
        }
        return nil
    }

    var body: some View {
        Section {
            if store.isInstalled {
                LabeledContent {
                    Text(store.shortCommit ?? "")
                        .font(.body.monospaced())
                        .foregroundStyle(.secondary)
                } label: {
                    Label {
                        Text("词库已安装")
                    } icon: {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .symbolRenderingMode(.hierarchical)
                    }
                }
            }

            if let activeProgress {
                LabeledContent {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityHidden(true)
                } label: {
                    Label(activeProgress.title, systemImage: activeProgress.symbol)
                }
            } else {
                switch store.state {
                case .preparing:
                    EmptyView()
                case .readyToInstall(let commit):
                    Button {
                        store.install(commit: commit)
                    } label: {
                        Label(store.isInstalled ? "安装更新" : "安装词库", systemImage: "tray.and.arrow.down")
                    }
                    .disabled(!keyboardEnabled || store.session.isBusy)
                case .idle:
                    if store.isInstalled {
                        Button {
                            store.checkAndUpdate(keyboardEnabled: keyboardEnabled)
                        } label: {
                            Label("检查更新", systemImage: "arrow.clockwise")
                        }
                        .disabled(!keyboardEnabled || store.session.isBusy)
                    } else {
                        Button {
                            store.downloadAndInstall(keyboardEnabled: keyboardEnabled)
                        } label: {
                            Label("下载词库", systemImage: "arrow.down.circle")
                        }
                        .disabled(store.session.isBusy)
                    }
                }
            }
        } header: {
            Text("词库")
        } footer: {
            if let prompt = store.session.prompt {
                ManagementStatus(session: store.session, prompt: prompt)
            } else if let feedback = store.feedback {
                FeedbackFooterText(message: feedback)
            } else if case .readyToInstall = store.state, !keyboardEnabled {
                Text("启用键盘后即可安装词库。")
            }
        }
        .onAppear {
            store.restorePreparedIfNeeded()
        }
    }
}
