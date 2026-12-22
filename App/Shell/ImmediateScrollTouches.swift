import SwiftUI
import UIKit

/// UIKit scroll views normally wait briefly to distinguish a tap from a drag.
struct ImmediateScrollTouches: UIViewRepresentable {
    func makeUIView(context: Context) -> Probe { Probe() }

    func updateUIView(_ view: Probe, context: Context) {
        view.configure()
    }

    final class Probe: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            configure()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            configure()
        }

        func configure() {
            isUserInteractionEnabled = false
            var ancestor = superview
            while let view = ancestor {
                if let scroll = view as? UIScrollView {
                    scroll.delaysContentTouches = false
                    return
                }
                ancestor = view.superview
            }
        }
    }
}
