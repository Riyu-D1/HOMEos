import CoreGraphics
import SwiftUI

/// Shell-only layout constants. Ask HOMEos measures and reserves its exact
/// overlay footprint itself; there is intentionally no hand-maintained fake-bar
/// inset here.
enum ShellLayout {
    /// Compact sidebar target within the owner-mandated 260–280 pt range.
    /// The lower end is deliberate: iPadOS sidebar chrome insets the measured
    /// list beyond this width, and 260 pt preserves at least the owner-required
    /// 748 pt detail width at 1024 pt landscape. `NavigationView` keeps the
    /// iPadOS 15 system sidebar/collapse behavior; `SidebarWidthConfigurator`
    /// applies this value through the public UISplitViewController width
    /// properties when that backing is present.
    static let sidebarWidth: CGFloat = 260
}
