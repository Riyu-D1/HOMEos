import SwiftUI
import UIKit

/// Zero-size probe that installs a touch-down observer on the window it is
/// embedded in. SwiftUI exposes no "any interaction anywhere" signal, which
/// the kiosk idle monitor needs: a zero-duration long-press recogniser fires
/// on every touch-down, and because it neither cancels touches nor requires
/// exclusive recognition, every control underneath behaves exactly as before.
///
/// The probe itself is invisible and hit-test transparent; it exists only to
/// reach the window object.
struct WindowInteractionProbe: UIViewRepresentable {
    var onInteraction: () -> Void

    func makeUIView(context: Context) -> ProbeView {
        ProbeView(onInteraction: onInteraction)
    }

    func updateUIView(_ uiView: ProbeView, context: Context) {
        uiView.onInteraction = onInteraction
    }

    final class ProbeView: UIView, UIGestureRecognizerDelegate {
        var onInteraction: () -> Void
        private var recognizer: UILongPressGestureRecognizer?

        init(onInteraction: @escaping () -> Void) {
            self.onInteraction = onInteraction
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            backgroundColor = .clear
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) is not supported")
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let window, recognizer == nil {
                let recognizer = UILongPressGestureRecognizer(target: self, action: #selector(handleTouchDown(_:)))
                // Zero-duration long press fires on touch-down rather than
                // after a hold. The defaults below keep it strictly passive:
                // it never cancels, delays or steals the touches it observes.
                recognizer.minimumPressDuration = 0
                recognizer.cancelsTouchesInView = false
                recognizer.delaysTouchesBegan = false
                recognizer.delegate = self
                window.addGestureRecognizer(recognizer)
                self.recognizer = recognizer
            } else if window == nil, let recognizer {
                recognizer.view?.removeGestureRecognizer(recognizer)
                self.recognizer = nil
            }
        }

        @objc private func handleTouchDown(_ recognizer: UILongPressGestureRecognizer) {
            if recognizer.state == .began {
                onInteraction()
            }
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            true
        }
    }
}
