import SwiftUI

struct SetupView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var isKeyboardEnabled = KeyboardExtensionInfo.isEnabled
    @State private var dictionaryStore = DictionaryStore()

    private var versionText: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }

    private var managementFooter: String? {
        if !isKeyboardEnabled {
            return "启用键盘后可使用同步与日志。"
        }
        if !dictionaryStore.isInstalled {
            return "安装词库后可配置同步。"
        }
        return nil
    }

    var body: some View {
        List {
            Section {
                Label {
                    Text(isKeyboardEnabled ? "键盘已启用" : "尚未启用键盘")
                } icon: {
                    if isKeyboardEnabled {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .symbolRenderingMode(.hierarchical)
                    } else {
                        Image(systemName: "keyboard")
                            .foregroundStyle(.secondary)
                    }
                }
                if !isKeyboardEnabled {
                    Button(action: KeyboardExtensionInfo.openKeyboardSettings) {
                        Label("前往键盘设置", systemImage: "gearshape")
                    }
                }
            } header: {
                Text("键盘")
            } footer: {
                if !isKeyboardEnabled {
                    Text("前往「设置」>「通用」>「键盘」添加 RIME for iOS，并开启「允许完全访问」。")
                }
            }

            DictionarySetup(store: dictionaryStore, keyboardEnabled: isKeyboardEnabled)

            Section {
                NavigationLink {
                    SyncSettingsView()
                } label: {
                    Label("同步", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(!dictionaryStore.isInstalled)
                NavigationLink {
                    DiagnosticsView()
                } label: {
                    Label("日志", systemImage: "doc.text.magnifyingglass")
                }
            } header: {
                Text("管理")
            } footer: {
                if let managementFooter {
                    Text(managementFooter)
                }
            }
            .disabled(!isKeyboardEnabled)

            Section("关于") {
                LabeledContent("版本", value: versionText)
            }
        }
        .navigationTitle("RIME for iOS")
        .modifier(ManagementConnection(session: dictionaryStore.session))
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active { isKeyboardEnabled = KeyboardExtensionInfo.isEnabled }
        }
    }
}
