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

/// Disjoint hit shape for a power tile body: the whole rectangular tile except
/// the top-leading square occupied by the detail affordance. The power button
/// and detail button remain siblings; the shape is what prevents their hit
/// targets from overlapping while preserving the visual continuous tile.
struct TilePowerHitShape: Shape {
    var notchSize: CGFloat = Theme.HitTarget.minimum

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let notch = min(notchSize, min(rect.width, rect.height))
        if rect.width > notch {
            path.addRect(CGRect(
                x: rect.minX + notch,
                y: rect.minY,
                width: rect.width - notch,
                height: notch
            ))
        }
        if rect.height > notch {
            path.addRect(CGRect(
                x: rect.minX,
                y: rect.minY + notch,
                width: rect.width,
                height: rect.height - notch
            ))
        }
        return path
    }
}
