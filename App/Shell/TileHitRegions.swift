import CoreGraphics
import SwiftUI

/// Pure geometry for the two sibling hit regions inside a device tile.
///
/// The detail affordance owns a leading/top 44×44 pt rectangle. The power/body
/// hit shape covers the rest of the tile but explicitly excludes that rectangle,
/// so the two controls never overlap even though the body visually fills the
/// whole rounded tile behind it.
enum TileHitRegionLayout {
    static var detailTargetSize: CGFloat {
        Theme.HitTarget.minimum
    }

    /// Leading/top detail rectangle. `LayoutDirection` is explicit so the
    /// geometry remains correct in right-to-left layouts.
    static func detailRect(in bounds: CGRect, layoutDirection: LayoutDirection) -> CGRect {
        let size = detailTargetSize
        let x: CGFloat
        switch layoutDirection {
        case .leftToRight:
            x = bounds.minX
        case .rightToLeft:
            x = bounds.maxX - size
        @unknown default:
            x = bounds.minX
        }
        return CGRect(x: x, y: bounds.minY, width: size, height: size)
    }

    /// Strict half-open rectangle containment. Treating the trailing/bottom
    /// edge as outside removes any boundary ambiguity when two adjacent hit
    /// regions touch; hit areas may abut but must not overlap.
    static func contains(_ point: CGPoint, in rect: CGRect) -> Bool {
        point.x >= rect.minX && point.x < rect.maxX
            && point.y >= rect.minY && point.y < rect.maxY
    }

    /// True for points in the tile body power/detail hit region: inside the
    /// tile bounds but outside the detail affordance's carved rectangle.
    static func bodyContains(
        point: CGPoint,
        in bounds: CGRect,
        layoutDirection: LayoutDirection
    ) -> Bool {
        guard contains(point, in: bounds) else { return false }
        return !contains(point, in: detailRect(in: bounds, layoutDirection: layoutDirection))
    }

    /// Testable invariant: no point in the supplied bounds is simultaneously
    /// in the detail target and the body target.
    static func regionsAreDisjoint(in bounds: CGRect, layoutDirection: LayoutDirection) -> Bool {
        let detail = detailRect(in: bounds, layoutDirection: layoutDirection)
        // Probe the rectangle edges as well as its centre. Because containment
        // is half-open, maxX/maxY themselves are outside the detail rectangle;
        // use clearly interior coordinates one point inside those edges. (The
        // detail target is fixed at 44 pt, so this remains strictly interior.)
        let probes = [
            CGPoint(x: detail.minX, y: detail.minY),
            CGPoint(x: detail.midX, y: detail.midY),
            CGPoint(x: detail.maxX - 1, y: detail.maxY - 1)
        ]
        return probes.allSatisfy { point in
            contains(point, in: detail) && !bodyContains(point: point, in: bounds, layoutDirection: layoutDirection)
        }
    }
}

/// The L-shaped hit-testing shape for a tile body control. It is applied to a
/// button that is a *sibling* of the detail button, never its parent, so the
/// accessibility tree and hit regions match the design contract.
struct TileBodyHitRegionShape: Shape {
    var layoutDirection: LayoutDirection

    func path(in rect: CGRect) -> Path {
        let detail = TileHitRegionLayout.detailRect(in: rect, layoutDirection: layoutDirection)
        var path = Path()

        if layoutDirection == .rightToLeft {
            // Detail occupies the top-right rectangle; the body is the
            // remaining L shape.
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: detail.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: detail.minX, y: detail.maxY))
            path.addLine(to: CGPoint(x: rect.maxX, y: detail.maxY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        } else {
            // Detail occupies the top-left rectangle.
            path.move(to: CGPoint(x: detail.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: detail.maxY))
            path.addLine(to: CGPoint(x: detail.maxX, y: detail.maxY))
        }
        path.closeSubpath()
        return path
    }
}
