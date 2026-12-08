import UIKit

enum KeyboardExtensionInfo {
    static var bundleIdentifier: String? {
        guard let extensionURL = Bundle.main.builtInPlugInsURL?.appendingPathComponent("RIMEKeyboard.appex") else {
            return nil
        }
        return Bundle(url: extensionURL)?.bundleIdentifier
    }

    static var isEnabled: Bool {
        guard let identifier = bundleIdentifier,
              let keyboards = UserDefaults.standard.stringArray(forKey: "AppleKeyboards") else { return false }
        return keyboards.contains { $0 == identifier || $0.hasPrefix(identifier + ":") }
    }

    @MainActor
    static var activeInputMode: UITextInputMode? {
        guard let identifier = bundleIdentifier else { return nil }
        let selector = NSSelectorFromString("identifier")
        return UITextInputMode.activeInputModes.first { mode in
            guard mode.responds(to: selector),
                  let value = mode.perform(selector)?.takeUnretainedValue() as? String else { return false }
            return value == identifier || value.hasPrefix(identifier + ":")
        }
    }

    @MainActor
    static func openKeyboardSettings() {
        let schemes = [
            "prefs:root=General&path=Keyboard/KEYBOARDS",
            "prefs:root=General&path=Keyboard",
            "App-Prefs:root=General&path=Keyboard/KEYBOARDS",
            "App-Prefs:root=General&path=Keyboard"
        ]
        var index = 0
        func tryNext() {
            guard index < schemes.count, let url = URL(string: schemes[index]) else {
                if let fallback = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(fallback)
                }
                return
            }
            index += 1
            UIApplication.shared.open(url) { opened in
                if !opened { tryNext() }
            }
        }
        tryNext()
    }
}
