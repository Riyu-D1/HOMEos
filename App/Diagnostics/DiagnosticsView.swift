import SwiftUI
import HomeCore

struct DiagnosticsView: UIViewControllerRepresentable {
    let controller: HomeController?
    let startupMessage: String?
    let startupError: String?
    let isActive: Bool

    func makeUIViewController(context: Context) -> DiagnosticsViewController {
        let viewController = DiagnosticsViewController()
        viewController.loadViewIfNeeded()
        return viewController
    }

    func updateUIViewController(_ uiViewController: DiagnosticsViewController, context: Context) {
        uiViewController.updateBackendState(
            controller: controller,
            startupMessage: startupMessage,
            startupError: startupError,
            isActive: isActive
        )
    }
}
