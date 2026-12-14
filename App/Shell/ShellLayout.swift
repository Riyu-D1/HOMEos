import CoreGraphics
import SwiftUI

/// Shell-only layout seams. The bottom inset reserves space for the real F7
/// Ask HOMEos bar without drawing a nonfunctional transitional bar.
enum ShellLayout {
    /// Compact sidebar target within the owner-mandated 260–280 pt range.
    /// `NavigationView` keeps the iPadOS 15 system sidebar/collapse behavior;
    /// `SidebarWidthConfigurator` applies this value through the public
    /// UISplitViewController width properties when that backing is present.
    static let sidebarWidth: CGFloat = 270

    /// Reserved bottom content inset for the future floating Ask HOMEos bar.
    /// F4 intentionally draws no fake command bar; this seam only prevents
    /// the final tile row from occupying the layout area F7 will overlay.
    static let askBarReservedBottomInset: CGFloat = 88
}
