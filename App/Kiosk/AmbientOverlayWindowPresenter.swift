import SwiftUI
import UIKit

/// Presents the ambient display in its own window above every app
/// presentation. SwiftUI sheets are separate presentation controllers, so a
/// plain in-hierarchy overlay would sit underneath an open device or sign-in
/// sheet. A dedicated window at `.alert + 1` covers sheets, consumes the waking
/// touch itself (the touch-down never reaches the dashboard or sheet below),
/// and lets the underlying sheet keep its unsaved edits untouched.
struct AmbientOverlayWindowPresenter: UIViewRepresentable {
    let onWake: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onWake: onWake)
    }

    func makeUIView(context: Context) -> HostView {
        let view = HostView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        view.coordinator = context.coordinator
        return view
    }

    func updateUIView(_ uiView: HostView, context: Context) {
        uiView.coordinator?.onWake = onWake
        uiView.attachIfNeeded()
    }

    static func dismantleUIView(_ uiView: HostView, coordinator: Coordinator) {
        coordinator.tearDown()
    }

    final class HostView: UIView {
        weak var coordinator: Coordinator?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            attachIfNeeded()
        }

        func attachIfNeeded() {
            guard let window, let scene = window.windowScene else { return }
            coordinator?.attach(to: scene)
        }
    }

    final class Coordinator {
        var onWake: () -> Void
        private var overlayWindow: UIWindow?
        private var hostingController: UIHostingController<AmbientOverlayView>?

        init(onWake: @escaping () -> Void) {
            self.onWake = onWake
        }

        func attach(to scene: UIWindowScene) {
            guard overlayWindow == nil else { return }
            let host = UIHostingController(rootView: AmbientOverlayView(onWake: { [weak self] in
                self?.onWake()
            }))
            host.view.backgroundColor = .clear
            let window = UIWindow(windowScene: scene)
            window.windowLevel = .alert + 1
            window.backgroundColor = .clear
            window.rootViewController = host
            window.isHidden = false
            overlayWindow = window
            hostingController = host
        }

        func tearDown() {
            overlayWindow?.isHidden = true
            overlayWindow = nil
            hostingController = nil
        }
    }
}
