import UIKit

/// iPadOS-15-safe keyboard overlap observer.
///
/// SwiftUI's later keyboard-layout conveniences are not available/consistent
/// for this deployment target, so the floating bar uses the long-supported
/// `UIResponder.keyboardWillChangeFrameNotification` contract and geometry only.
/// No custom continuous animation is introduced; keyboard motion remains the
/// system-provided motion allowed by the design rules.
final class AskHomeKeyboardObserver: ObservableObject {
    @Published private(set) var overlapHeight: CGFloat = 0
    @Published private(set) var bottomSafeAreaInset: CGFloat = 0

    private let notificationCenter: NotificationCenter
    private var observers: [NSObjectProtocol] = []

    init(notificationCenter: NotificationCenter = .default) {
        self.notificationCenter = notificationCenter
        self.bottomSafeAreaInset = Self.foregroundKeyRootView()?.safeAreaInsets.bottom ?? 0
        for name in [
            UIResponder.keyboardWillShowNotification,
            UIResponder.keyboardWillChangeFrameNotification,
            UIResponder.keyboardWillHideNotification
        ] {
            let observer = notificationCenter.addObserver(
                forName: name,
                object: nil,
                queue: .main
            ) { [weak self] notification in
                self?.update(with: notification)
            }
            observers.append(observer)
        }
    }

    deinit {
        for observer in observers {
            notificationCenter.removeObserver(observer)
        }
    }

    private func update(with notification: Notification) {
        bottomSafeAreaInset = Self.foregroundKeyRootView()?.safeAreaInsets.bottom ?? bottomSafeAreaInset
        guard let endFrame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else {
            setOverlapHeight(0)
            return
        }
        setOverlapHeight(Self.overlapHeight(forKeyboardScreenFrame: endFrame))
    }

    private func setOverlapHeight(_ newValue: CGFloat) {
        guard overlapHeight != newValue else { return }
        overlapHeight = newValue
    }

    /// Converts the keyboard's screen-coordinate end frame into the foreground
    /// key window's root-view coordinate space and returns pure geometric
    /// overlap. Multi-window selection is intentionally conservative: the
    /// active scene's key window is the container a shell overlay will use.
    static func overlapHeight(forKeyboardScreenFrame screenFrame: CGRect) -> CGFloat {
        guard let rootView = foregroundKeyRootView() else { return 0 }
        let frameInRoot = rootView.convert(screenFrame, from: nil)
        return AskHomeBarMetrics.keyboardOverlap(frameEnd: frameInRoot, containerBounds: rootView.bounds)
    }

    private static func foregroundKeyRootView() -> UIView? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let orderedScenes = scenes.sorted { left, right in
            activationRank(left.activationState) < activationRank(right.activationState)
        }
        for scene in orderedScenes {
            if let window = scene.windows.first(where: \.isKeyWindow) ?? scene.windows.first {
                return window.rootViewController?.view ?? window
            }
        }
        return nil
    }

    private static func activationRank(_ state: UIWindowScene.ActivationState) -> Int {
        switch state {
        case .foregroundActive: return 0
        case .foregroundInactive: return 1
        case .background: return 2
        case .unattached: return 3
        @unknown default: return 4
        }
    }
}
