import CoreGraphics
import SwiftUI

/// Orientation input for the grid's preferred column caps. The actual
/// available width remains the primary input — orientation only selects the
/// owner's preferred cap on iPad-mini-sized full-width surfaces, never the
/// column count by itself.
enum TileGridOrientation: Equatable, Sendable {
    case portrait
    case landscape
}

/// Pure, testable tile-grid column math implementing the owner column
/// behavior in design-system.md section 4:
///
/// - minimum standard tile width 168 pt with 20 pt horizontal margins and
///   12 pt gaps;
/// - preferred four columns in landscape and three in portrait on
///   iPad-mini-sized full-width surfaces — the caps are deliberate, so a
///   fourth narrow portrait column is never added merely because the
///   arithmetic minimum fits;
/// - narrower intermediate/split widths reduce below the preferred count
///   while preserving at least 168 pt per tile where possible;
/// - at accessibility Dynamic Type sizes (AX1–AX5) the grid is exactly one
///   column in portrait and landscape — never a two-column accessibility
///   layout;
/// - the count is always at least one and the layout never implies
///   horizontal scrolling.
enum TileGridLayout {

    /// Column count for an available width. `availableWidth` is the actual
    /// detail surface width after the sidebar, separators and any chrome —
    /// callers measure real width rather than assuming device frames.
    static func columnCount(
        availableWidth: CGFloat,
        orientation: TileGridOrientation,
        isAccessibilityTextSize: Bool
    ) -> Int {
        // Owner accessibility mandate: exactly one column at AX1–AX5 in both
        // orientations, regardless of width.
        if isAccessibilityTextSize {
            return 1
        }
        let preferredCap: Int
        switch orientation {
        case .landscape:
            preferredCap = Theme.Tile.preferredLandscapeColumns
        case .portrait:
            preferredCap = Theme.Tile.preferredPortraitColumns
        }
        return max(1, min(preferredCap, fittedColumnCount(availableWidth: availableWidth)))
    }

    /// The maximum number of minimum-width tiles that fit in an available
    /// width, accounting for the mandated 20 pt horizontal margins and 12 pt
    /// gaps. Never less than one: below the minimum width a single column
    /// compresses rather than scrolling horizontally.
    static func fittedColumnCount(availableWidth: CGFloat) -> Int {
        var columns = 1
        while minimumDetailWidth(forColumns: columns + 1) <= availableWidth {
            columns += 1
        }
        return columns
    }

    /// The minimum detail width in which `columns` minimum-width tiles fit,
    /// including horizontal margins and inter-tile gaps. For four columns this
    /// is exactly 748 pt, matching the documented calculation.
    static func minimumDetailWidth(forColumns columns: Int) -> CGFloat {
        precondition(columns >= 1, "Column count must be at least one")
        let count = CGFloat(columns)
        return count * Theme.Tile.minimumWidth
            + (count - 1) * Theme.Spacing.tileSpacing
            + 2 * Theme.Spacing.horizontalScreenMargin
    }

    /// The actual tile width for a column count within an available width,
    /// after horizontal margins and gaps. At the documented full-screen
    /// portrait width of 768 pt and three columns this is 234.7 pt.
    ///
    /// Never negative: widths at or below the horizontal-margin total (or any
    /// degenerate width/column combination) clamp to zero rather than
    /// producing upside-down layout math. Callers in such narrow contexts are
    /// already in the compressed single-column regime.
    static func tileWidth(availableWidth: CGFloat, columns: Int) -> CGFloat {
        precondition(columns >= 1, "Column count must be at least one")
        let count = CGFloat(columns)
        let usable = availableWidth
            - 2 * Theme.Spacing.horizontalScreenMargin
            - (count - 1) * Theme.Spacing.tileSpacing
        return max(0, usable / count)
    }

    /// True when a SwiftUI content size category is an accessibility size
    /// (Accessibility Medium through Accessibility Extra Extra Extra Large),
    /// triggering the single-column rule. Expressed as a total function of the
    /// category rather than `isAccessibilityCategory` so the mapping is
    /// explicit and testable.
    static func isAccessibilityTextSize(_ category: ContentSizeCategory) -> Bool {
        switch category {
        case .accessibilityMedium,
             .accessibilityLarge,
             .accessibilityExtraLarge,
             .accessibilityExtraExtraLarge,
             .accessibilityExtraExtraExtraLarge:
            return true
        default:
            return false
        }
    }
}
