import SwiftUI
import UIKit

/// SwiftUI has no environment value for the Increase Contrast accessibility
/// setting (`UIAccessibility.isDarkerSystemColorsEnabled`) on iPadOS 15 — or
/// any later version — so the design system bridges it explicitly. The pure
/// fallback policy lives in `TileFillPolicy`; this file only concerns itself
/// with delivering the truthful setting into the view hierarchy and keeping
/// it current when the user changes it while the app is running.

private struct HOMEosIncreaseContrastKey: EnvironmentKey {
    // Evaluated when the environment resolves without an explicit value, so
    // unbridged hierarchies still read the real system setting once.
    static var defaultValue: Bool { UIAccessibility.isDarkerSystemColorsEnabled }
}

extension EnvironmentValues {
    /// True when the user has enabled Increase Contrast (UIKit "darker system
    /// colors"). Feed through `View.homeosAccessibilityEnvironment()` at the
    /// root so changes while the app is running invalidate dependent views.
    var homeosIncreaseContrast: Bool {
        get { self[HOMEosIncreaseContrastKey.self] }
        set { self[HOMEosIncreaseContrastKey.self] = newValue }
    }
}

/// Publishes the UIKit Increase Contrast setting, including live changes.
final class IncreaseContrastObserver: ObservableObject {
    @Published private(set) var isEnabled: Bool

    init() {
        self.isEnabled = UIAccessibility.isDarkerSystemColorsEnabled
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(settingDidChange),
            name: UIAccessibility.darkerSystemColorsStatusDidChangeNotification,
            object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func settingDidChange() {
        isEnabled = UIAccessibility.isDarkerSystemColorsEnabled
    }
}

private struct HOMEosAccessibilityEnvironmentModifier: ViewModifier {
    @StateObject private var increaseContrast = IncreaseContrastObserver()

    func body(content: Content) -> some View {
        content
            .environment(\.homeosIncreaseContrast, increaseContrast.isEnabled)
    }
}

extension View {
    /// Installs design-system accessibility environment bridging at the root
    /// of a hierarchy. Reduce Motion and Reduce Transparency already have
    /// native iPadOS 15 environment values (`\.accessibilityReduceMotion`,
    /// `\.accessibilityReduceTransparency`); this bridge exists because
    /// Increase Contrast does not.
    func homeosAccessibilityEnvironment() -> some View {
        modifier(HOMEosAccessibilityEnvironmentModifier())
    }
}
