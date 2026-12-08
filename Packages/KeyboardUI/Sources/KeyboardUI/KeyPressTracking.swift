import Foundation
import SwiftUI
import UIKit

@MainActor
final class KeyPressRepeater {
    private var repetition: Task<Void, Never>?
    private var fire: () -> Void
    private let feedback: () -> Void

    init(fire: @escaping () -> Void = {}, feedback: @escaping () -> Void) {
        self.fire = fire
        self.feedback = feedback
    }

    func startPress(fire: @escaping () -> Void) {
        endPress()
        self.fire = fire
        fire()
        repetition = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(500))
                while !Task.isCancelled {
                    guard let self else { return }
                    self.fire()
                    self.feedback()
                    try await Task.sleep(for: .milliseconds(100))
                }
            } catch {}
        }
    }

    func endPress() {
        repetition?.cancel()
        repetition = nil
    }
}

struct KeyTouchTracker: UIViewRepresentable {
    let onPress: () -> Void
    let onRelease: () -> Void
    let onCancel: () -> Void

    func makeUIView(context: Context) -> TrackerView {
        let view = TrackerView()
        view.onPress = onPress
        view.onRelease = onRelease
        view.onCancel = onCancel
        return view
    }

    func updateUIView(_ uiView: TrackerView, context: Context) {
        uiView.onPress = onPress
        uiView.onRelease = onRelease
        uiView.onCancel = onCancel
    }

    final class TrackerView: UIView {
        var onPress: (() -> Void)?
        var onRelease: (() -> Void)?
        var onCancel: (() -> Void)?

        private enum State {
            case idle
            case pressing(UITouch)
            case drifted(UITouch)
        }

        private var state: State = .idle

        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            bounds.contains(point) ? self : nil
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            super.touchesBegan(touches, with: event)
            guard case .idle = state, let touch = touches.first else { return }
            state = .pressing(touch)
            onPress?()
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            super.touchesMoved(touches, with: event)
            guard case .pressing(let touch) = state, touches.contains(touch) else { return }
            let tolerance: CGFloat = 20
            let location = touch.location(in: self)
            if !bounds.insetBy(dx: -tolerance, dy: -tolerance).contains(location) {
                state = .drifted(touch)
                onCancel?()
            }
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            super.touchesEnded(touches, with: event)
            finish(touches, cancelled: false)
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            super.touchesCancelled(touches, with: event)
            finish(touches, cancelled: true)
        }

        private func finish(_ touches: Set<UITouch>, cancelled: Bool) {
            switch state {
            case .pressing(let touch) where touches.contains(touch):
                state = .idle
                if cancelled { onCancel?() } else { onRelease?() }
            case .drifted(let touch) where touches.contains(touch):
                state = .idle
            default: break
            }
        }
    }
}
