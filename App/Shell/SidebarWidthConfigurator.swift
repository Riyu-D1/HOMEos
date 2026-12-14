import SwiftUI
import UIKit

/// iPadOS 15 compatibility seam for the owner-required compact sidebar.
///
/// SwiftUI's iOS 15 `NavigationView` has no public column-width modifier (the
/// SwiftUI modifier arrived with `NavigationSplitView` in iOS 16). The shell
/// still uses `NavigationView`; this zero-sized controller only configures the
/// public `UISplitViewController` width properties when the iPadOS 15 runtime
/// exposes one for this column. If no split controller is present it no-ops
/// rather than using a custom window or replacement navigation implementation.
struct SidebarWidthConfigurator: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller {
        Controller()
    }

    func updateUIViewController(_ uiViewController: Controller, context: Context) {
        uiViewController.configureSplitWidth()
    }

    final class Controller: UIViewController {
        override func viewDidLoad() {
            super.viewDidLoad()
            // The representable is a control-tree probe only. Even though
            // SwiftUI backgrounds are not intended to intercept input, make
            // that explicit so the sidebar's rows always own hit testing.
            view.isUserInteractionEnabled = false
            view.backgroundColor = .clear
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            configureSplitWidth()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            configureSplitWidth()
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            configureSplitWidth()
        }

        func configureSplitWidth() {
            guard let splitViewController = enclosingSplitViewController() else { return }
            let width = max(splitViewController.view.bounds.width, 1)
            let desiredFraction = min(0.9, max(0.1, ShellLayout.sidebarWidth / width))

            if abs(splitViewController.preferredPrimaryColumnWidthFraction - desiredFraction) > 0.001 {
                splitViewController.preferredPrimaryColumnWidthFraction = desiredFraction
            }
            // iOS 14+ absolute width takes precedence over the legacy
            // fraction where the backing controller honours both. Keeping the
            // fraction as well preserves the no-op/degraded behavior of older
            // classic split-controller presentations without replacing
            // NavigationView or reaching into private view structure.
            if splitViewController.preferredPrimaryColumnWidth != ShellLayout.sidebarWidth {
                splitViewController.preferredPrimaryColumnWidth = ShellLayout.sidebarWidth
            }
            if splitViewController.maximumPrimaryColumnWidth != ShellLayout.sidebarWidth {
                splitViewController.maximumPrimaryColumnWidth = ShellLayout.sidebarWidth
            }
        }

        private func enclosingSplitViewController() -> UISplitViewController? {
            if let splitViewController {
                return splitViewController
            }
            var ancestor = parent
            while let current = ancestor {
                if let split = current as? UISplitViewController {
                    return split
                }
                ancestor = current.parent
            }
            guard let root = view.window?.rootViewController else { return nil }
            return findSplitViewController(in: root)
        }

        private func findSplitViewController(in controller: UIViewController) -> UISplitViewController? {
            if let split = controller as? UISplitViewController {
                return split
            }
            for child in controller.children {
                if let split = findSplitViewController(in: child) {
                    return split
                }
            }
            return nil
        }
    }
}
