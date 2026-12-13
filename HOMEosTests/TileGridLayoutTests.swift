import Testing
import SwiftUI
@testable import HOMEos

/// Verifies the owner column behavior of the tile grid: minimum 168 pt tile
/// width, preferred 4 landscape/3 portrait columns on iPad-mini-sized
/// full-width surfaces, reduced columns in narrower widths, exactly one
/// column at accessibility Dynamic Type sizes, and never horizontal scrolling
/// (design-system.md section 4).
struct TileGridLayoutTests {

    private func columns(
        width: Double,
        orientation: TileGridOrientation,
        accessibility: Bool = false
    ) -> Int {
        TileGridLayout.columnCount(
            availableWidth: width,
            orientation: orientation,
            isAccessibilityTextSize: accessibility
        )
    }

    // MARK: Preferred counts on full-width iPad mini surfaces

    @Test func landscapeDetailWidthFitsFourColumns() {
        // Four columns require at least 4×168 + 3×12 + 2×20 = 748 pt of
        // detail width, per the documented calculation.
        #expect(TileGridLayout.minimumDetailWidth(forColumns: 4) == 748)
        #expect(columns(width: 748, orientation: .landscape) == 4)
        // One point less drops to three rather than compressing below 168 pt.
        #expect(columns(width: 747, orientation: .landscape) == 3)
    }

    @Test func landscapeSidebarScenarioKeepsFourColumns() {
        // A 1024 pt-wide mini 4 with a 260–275 pt compact sidebar leaves
        // roughly 749–764 pt of detail width: four columns at about
        // 168–172 pt per tile.
        for sidebarWidth in [260.0, 275.0] {
            let detailWidth = 1024 - sidebarWidth
            #expect(columns(width: detailWidth, orientation: .landscape) == 4)
            let tileWidth = TileGridLayout.tileWidth(availableWidth: detailWidth, columns: 4)
            #expect(tileWidth >= 168)
            #expect(tileWidth <= 172)
        }
    }

    @Test func portraitFullWidthIsThreeColumnsDespiteFittingFour() {
        // Width 768 arithmetically fits four minimum-width columns (748 ≤ 768),
        // but the owner mandates three preferred portrait columns.
        #expect(TileGridLayout.fittedColumnCount(availableWidth: 768) == 4)
        #expect(columns(width: 768, orientation: .portrait) == 3)
    }

    @Test func portraitTileWidthMatchesDocumentedExample() {
        // Portrait (768 − 40 − 24) / 3 ≈ 234.7.
        let width = TileGridLayout.tileWidth(availableWidth: 768, columns: 3)
        #expect(abs(width - 234.7) < 0.05)
    }

    @Test func landscapeCapIsNeverExceeded() {
        // Even very wide surfaces stay at the preferred four in landscape.
        #expect(columns(width: 1366, orientation: .landscape) == 4)
        // …and three in portrait.
        #expect(columns(width: 1024, orientation: .portrait) == 3)
    }

    // MARK: Narrower intermediate/split widths reduce columns

    @Test func splitWidthsReduceBelowPreferredCount() {
        // Three columns need 3×168 + 2×12 + 40 = 568 pt.
        #expect(TileGridLayout.minimumDetailWidth(forColumns: 3) == 568)
        #expect(columns(width: 568, orientation: .landscape) == 3)
        #expect(columns(width: 567, orientation: .landscape) == 2)

        // Two columns need 2×168 + 12 + 40 = 388 pt.
        #expect(TileGridLayout.minimumDetailWidth(forColumns: 2) == 388)
        #expect(columns(width: 388, orientation: .landscape) == 2)
        #expect(columns(width: 387, orientation: .landscape) == 1)

        // A half-screen landscape split around 507 pt yields two columns.
        #expect(columns(width: 507, orientation: .landscape) == 2)
        // Narrow multitasking widths yield one column.
        #expect(columns(width: 320, orientation: .portrait) == 1)
    }

    @Test func narrowestWidthsNeverDropBelowOneColumn() {
        // Below one minimum tile width plus margins the grid compresses its
        // single column; it never implies horizontal scrolling or zero columns.
        #expect(columns(width: 207, orientation: .portrait) == 1)
        #expect(columns(width: 168, orientation: .portrait) == 1)
        #expect(columns(width: 100, orientation: .landscape) == 1)
        #expect(columns(width: 0, orientation: .portrait) == 1)
    }

    // MARK: Accessibility Dynamic Type sizes

    @Test func accessibilitySizesAreExactlyOneColumnInBothOrientations() {
        // Owner mandate: AX1–AX5 becomes a single column in portrait AND
        // landscape — never a two-column accessibility layout.
        for orientation in [TileGridOrientation.portrait, .landscape] {
            for width in [768.0, 1024.0, 1366.0] {
                #expect(columns(width: width, orientation: orientation, accessibility: true) == 1)
            }
        }
    }

    @Test func accessibilityCategoryMapping() {
        for category in [
            ContentSizeCategory.accessibilityMedium,
            .accessibilityLarge,
            .accessibilityExtraLarge,
            .accessibilityExtraExtraLarge,
            .accessibilityExtraExtraExtraLarge
        ] {
            #expect(TileGridLayout.isAccessibilityTextSize(category))
        }
        for category in [
            ContentSizeCategory.extraSmall,
            .small,
            .medium,
            .large,
            .extraLarge,
            .extraExtraLarge,
            .extraExtraExtraLarge
        ] {
            #expect(!TileGridLayout.isAccessibilityTextSize(category))
        }
    }

    // MARK: Width math consistency

    @Test func fittedColumnsNeverCompressTilesBelowMinimum() {
        // Whenever the fitted count exceeds one, tiles keep at least the
        // 168 pt minimum width.
        for width in stride(from: 208.0, through: 1400.0, by: 13.5) {
            let fitted = TileGridLayout.fittedColumnCount(availableWidth: width)
            #expect(fitted >= 1)
            if fitted > 1 {
                let tileWidth = TileGridLayout.tileWidth(availableWidth: width, columns: fitted)
                #expect(tileWidth >= 168 - 0.01)
            }
        }
    }

    @Test func minimumDetailWidthMath() {
        #expect(TileGridLayout.minimumDetailWidth(forColumns: 1) == 208)
        #expect(TileGridLayout.minimumDetailWidth(forColumns: 2) == 388)
        #expect(TileGridLayout.minimumDetailWidth(forColumns: 3) == 568)
        #expect(TileGridLayout.minimumDetailWidth(forColumns: 4) == 748)
    }

    // MARK: Degenerate-width clamping

    @Test func tileWidthNeverReturnsNegative() {
        // Widths at or below the horizontal-margin total must clamp to zero
        // rather than producing negative (upside-down) layout math. The two
        // margins alone consume 40 pt; gaps consume more as columns grow.
        for width in [0.0, 1.0, 20.0, 39.9, 40.0] {
            #expect(TileGridLayout.tileWidth(availableWidth: width, columns: 1) == 0)
            #expect(TileGridLayout.tileWidth(availableWidth: width, columns: 3) == 0)
        }
        // Just past the margin total the single column becomes positive.
        #expect(TileGridLayout.tileWidth(availableWidth: 41, columns: 1) > 0)
        // Degenerate column arithmetic never goes negative either.
        for width in stride(from: 0.0, through: 60.0, by: 3.7) {
            for columnCount in 1...4 {
                #expect(TileGridLayout.tileWidth(availableWidth: width, columns: columnCount) >= 0)
            }
        }
    }
}
