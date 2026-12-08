import SwiftUI

public enum KeyEdge: Sendable {
    case leading
    case middle
    case trailing
}

public struct Key: View {
    let descriptor: KeyDescriptor
    let theme: Theme
    let shiftState: ShiftState
    let edge: KeyEdge
    let action: (KeyCapAction) -> Void

    @State private var isPressed = false
    @State private var repeater: KeyPressRepeater?

    private var previewText: String? {
        guard case .character = descriptor.action else { return nil }
        return descriptor.label
    }

    private var isLowercaseLetter: Bool {
        guard descriptor.label.count == 1, let scalar = descriptor.label.unicodeScalars.first else { return false }
        return ("a"..."z").contains(scalar)
    }

    public init(
        descriptor: KeyDescriptor,
        theme: Theme,
        shiftState: ShiftState = .lowercase,
        edge: KeyEdge = .middle,
        action: @escaping (KeyCapAction) -> Void
    ) {
        self.descriptor = descriptor
        self.theme = theme
        self.shiftState = shiftState
        self.edge = edge
        self.action = action
    }

    public var body: some View {
        Group {
            if descriptor.action.isBackspace {
                repeatableKeyBody
            } else {
                Button(action: { action(descriptor.action) }) {
                    styledLabel
                }
                .buttonStyle(
                    KeyButtonStyle(
                        theme: theme,
                        style: descriptor.style,
                        previewText: previewText,
                        edge: edge,
                        pressed: $isPressed
                    )
                )
            }
        }
        .zIndex(isPressed ? 1 : 0)
    }

    private var styledLabel: some View {
        keyLabel
            .transaction { $0.animation = nil }
            .contentTransition(.identity)
            .foregroundStyle(foregroundColor)
    }

    private var repeatableKeyBody: some View {
        styledLabel
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .keyBackground(
                isPressed: isPressed,
                style: descriptor.style,
                theme: theme
            )
            .contentShape(Rectangle())
            .animation(.easeOut(duration: 0.05), value: isPressed)
            .overlay {
                KeyTouchTracker(
                    onPress: {
                        guard !isPressed else { return }
                        isPressed = true
                        KeyboardFeedback.play()
                        let activeRepeater = repeater ?? KeyPressRepeater(feedback: { KeyboardFeedback.play() })
                        repeater = activeRepeater
                        activeRepeater.startPress { action(descriptor.action) }
                    },
                    onRelease: {
                        isPressed = false
                        repeater?.endPress()
                    },
                    onCancel: {
                        isPressed = false
                        repeater?.endPress()
                    }
                )
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("删除")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { action(descriptor.action) }
            .onDisappear {
                isPressed = false
                repeater?.endPress()
            }
    }

    @ViewBuilder
    private var keyLabel: some View {
        switch descriptor.action {
        case .backspace:
            Image(systemName: "delete.left")
                .font(.system(size: theme.iconFontSize, weight: .regular))
                .accessibilityLabel("删除")
        case .space:
            Color.clear
                .accessibilityLabel("空格")
        case .return:
            if descriptor.label == "⏎" {
                Image(systemName: "return")
                    .font(.system(size: theme.iconFontSize, weight: .regular))
                    .accessibilityLabel("确认")
            } else {
                Text(descriptor.label)
                    .font(.system(size: theme.specialKeyFontSize, weight: .regular))
                    .accessibilityLabel(descriptor.label)
            }
        case .numbers, .letters, .symbols:
            Text(descriptor.label)
                .font(.system(size: theme.specialKeyFontSize, weight: .regular))
                .accessibilityLabel(descriptor.label)
        case .toggleLanguage:
            Text(descriptor.label)
                .font(.system(size: theme.specialKeyFontSize, weight: .regular))
                .accessibilityHint("切换中英文输入")
        case .shift:
            Image(systemName: shiftState == .lowercase ? "shift" : "shift.fill")
                .font(.system(size: theme.iconFontSize, weight: shiftState == .uppercaseLocked ? .medium : .regular))
                .contentTransition(.identity)
                .accessibilityLabel(shiftAccessibilityLabel)
        case .character:
            Text(descriptor.label)
                .font(theme.font)
                .offset(y: isLowercaseLetter ? -1.5 : 0)
                .accessibilityLabel(descriptor.label)
        }
    }

    private var shiftAccessibilityLabel: String {
        switch shiftState {
        case .lowercase: "大写"
        case .uppercaseOnce: "取消大写"
        case .uppercaseLocked: "大写锁定"
        }
    }

    private var foregroundColor: Color {
        descriptor.style == .confirm && !isPressed ? .white : theme.keyForeground
    }
}

private struct KeyButtonStyle: ButtonStyle {
    let theme: Theme
    let style: KeyStyle
    let previewText: String?
    let edge: KeyEdge
    let pressed: Binding<Bool>

    private var previewOffsetX: CGFloat {
        switch edge {
        case .leading: 4
        case .middle: 0
        case .trailing: -4
        }
    }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .keyBackground(
                isPressed: configuration.isPressed,
                style: style,
                theme: theme
            )
            .contentShape(Rectangle())
            .overlay(alignment: .top) {
                if configuration.isPressed, let previewText {
                    Text(previewText)
                        .font(.system(size: theme.previewFontSize, weight: .regular))
                        .foregroundStyle(theme.keyForeground)
                        .frame(width: theme.previewBubbleWidth, height: theme.previewBubbleHeight)
                        .background(
                            RoundedRectangle(cornerRadius: theme.previewBubbleCornerRadius, style: .continuous)
                                .fill(theme.previewBubbleBackground)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: theme.previewBubbleCornerRadius, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
                        )
                        .floatingShadow()
                        .offset(x: previewOffsetX, y: theme.previewBubbleOffsetY)
                        .allowsHitTesting(false)
                        .transition(.identity)
                }
            }
            .transaction { $0.animation = nil }
            .onChange(of: configuration.isPressed) { _, isPressed in
                pressed.wrappedValue = isPressed
                if isPressed {
                    KeyboardFeedback.play()
                }
            }
    }
}
