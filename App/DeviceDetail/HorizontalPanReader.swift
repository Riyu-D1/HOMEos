import SwiftUI
import UIKit

/// Horizontal-only pan for a control that sits inside a vertical scroll view.
///
/// A SwiftUI `DragGesture` cannot fail on vertical movement: once it begins
/// it owns the touch, so the enclosing scroll view never pans, whether the
/// drag is attached with `.gesture` or `.simultaneousGesture`. This reader
/// installs a UIKit pan recognizer on the enclosing scroll view instead. It
/// only receives touches that start inside this view's bounds, only begins
/// when `PillSliderModel.dragAxis` classifies the movement as horizontal, and
/// the scroll view's own pan waits for it to fail. A vertical pan therefore
/// fails this recognizer and scrolls normally. Works on iOS 15 and later.
struct HorizontalPanReader: UIViewRepresentable {
    let isEnabled: Bool
    /// Touch x in this view's coordinate space, plus the view's width.
    let onChanged: (_ locationX: CGFloat, _ width: CGFloat) -> Void
    /// `cancelled` is true when the system cancelled the pan.
    let onEnded: (_ cancelled: Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> AnchorView {
        let view = AnchorView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        view.coordinator = context.coordinator
        return view
    }

    func updateUIView(_ view: AnchorView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.recognizer.isEnabled = isEnabled
    }

    static func dismantleUIView(_ view: AnchorView, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class AnchorView: UIView {
        weak var coordinator: Coordinator?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            coordinator?.attach(to: self)
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: HorizontalPanReader
        private(set) lazy var recognizer: UIPanGestureRecognizer = {
            let recognizer = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
            recognizer.delegate = self
            recognizer.maximumNumberOfTouches = 1
            return recognizer
        }()
        private weak var anchor: UIView?
        private weak var host: UIView?

        init(parent: HorizontalPanReader) {
            self.parent = parent
        }

        func attach(to anchor: UIView) {
            self.anchor = anchor
            let newHost: UIView? = anchor.window == nil ? nil : (Self.enclosingScrollView(of: anchor) ?? anchor.window)
            guard newHost !== host else { return }
            detach()
            guard let newHost else { return }
            newHost.addGestureRecognizer(recognizer)
            host = newHost
        }

        func detach() {
            host?.removeGestureRecognizer(recognizer)
            host = nil
        }

        private static func enclosingScrollView(of view: UIView) -> UIScrollView? {
            var current = view.superview
            while let candidate = current {
                if let scrollView = candidate as? UIScrollView {
                    return scrollView
                }
                current = candidate.superview
            }
            return nil
        }

        @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
            guard let anchor else { return }
            switch recognizer.state {
            case .began, .changed:
                parent.onChanged(recognizer.location(in: anchor).x, anchor.bounds.width)
            case .ended:
                parent.onEnded(false)
            case .cancelled, .failed:
                parent.onEnded(true)
            default:
                break
            }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let anchor, anchor.window != nil else { return false }
            return anchor.bounds.contains(touch.location(in: anchor))
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let anchor, let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let translation = pan.translation(in: anchor)
            // UIKit asks once its own pan hysteresis has passed, which can be
            // as little as a few points, so the model's jitter dead zone is
            // not applied again here; only the direction-dominance rule is.
            return PillSliderModel.dragAxis(
                translation: CGSize(width: translation.x, height: translation.y),
                decisionDistance: 0
            ) == .horizontal
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            // The scroll view's pan waits for this recognizer to fail, so a
            // horizontal pill drag never also scrolls the detail surface.
            guard let scrollView = host as? UIScrollView else { return false }
            return otherGestureRecognizer === scrollView.panGestureRecognizer
        }
    }
}
