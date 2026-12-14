import CoreGraphics
import SwiftUI
import Testing
@testable import HOMEos

/// Verifies the non-overlapping sibling hit-region geometry required for tile
/// body power/detail interaction (design-system.md sections 6 and 11).
struct TileHitRegionTests {

    @Test func detailTargetIsExactlyMinimumHitTargetAtLeadingTopInLTR() {
        let bounds = CGRect(x: 10, y: 20, width: 200, height: Theme.Tile.minimumHeight)
        let detail = TileHitRegionLayout.detailRect(in: bounds, layoutDirection: .leftToRight)

        #expect(detail.origin == CGPoint(x: 10, y: 20))
        #expect(detail.size == CGSize(width: Theme.HitTarget.minimum, height: Theme.HitTarget.minimum))
        #expect(detail.width == 44)
        #expect(detail.height == 44)
    }

    @Test func detailTargetMovesToLeadingTopInRTL() {
        let bounds = CGRect(x: 10, y: 20, width: 200, height: Theme.Tile.minimumHeight)
        let detail = TileHitRegionLayout.detailRect(in: bounds, layoutDirection: .rightToLeft)

        // Leading in RTL is the visually trailing/right edge.
        #expect(detail.minX == bounds.maxX - Theme.HitTarget.minimum)
        #expect(detail.minY == bounds.minY)
        #expect(detail.width == Theme.HitTarget.minimum)
        #expect(detail.height == Theme.HitTarget.minimum)
    }

    @Test func detailInteriorIsExcludedFromBodyRegionInLTR() {
        let bounds = CGRect(x: 0, y: 0, width: 200, height: Theme.Tile.minimumHeight)

        // Points inside the 44×44 detail square are detail-only.
        #expect(!TileHitRegionLayout.bodyContains(point: CGPoint(x: 1, y: 1), in: bounds, layoutDirection: .leftToRight))
        #expect(!TileHitRegionLayout.bodyContains(point: CGPoint(x: 43.9, y: 43.9), in: bounds, layoutDirection: .leftToRight))

        // The strict half-open boundary belongs to the body rather than being
        // claimed by both controls. Horizontal and vertical escapes both work.
        #expect(TileHitRegionLayout.bodyContains(point: CGPoint(x: 44, y: 1), in: bounds, layoutDirection: .leftToRight))
        #expect(TileHitRegionLayout.bodyContains(point: CGPoint(x: 1, y: 44), in: bounds, layoutDirection: .leftToRight))
        #expect(TileHitRegionLayout.bodyContains(point: CGPoint(x: 100, y: 100), in: bounds, layoutDirection: .leftToRight))
        #expect(!TileHitRegionLayout.bodyContains(point: CGPoint(x: 200, y: 100), in: bounds, layoutDirection: .leftToRight))
        #expect(!TileHitRegionLayout.bodyContains(point: CGPoint(x: 100, y: Theme.Tile.minimumHeight), in: bounds, layoutDirection: .leftToRight))
    }

    @Test func detailInteriorIsExcludedFromBodyRegionInRTL() {
        let bounds = CGRect(x: 0, y: 0, width: 200, height: Theme.Tile.minimumHeight)
        let detail = TileHitRegionLayout.detailRect(in: bounds, layoutDirection: .rightToLeft)

        #expect(!TileHitRegionLayout.bodyContains(point: CGPoint(x: detail.midX, y: detail.midY), in: bounds, layoutDirection: .rightToLeft))
        #expect(TileHitRegionLayout.bodyContains(point: CGPoint(x: detail.minX - 0.1, y: detail.midY), in: bounds, layoutDirection: .rightToLeft))
        #expect(TileHitRegionLayout.bodyContains(point: CGPoint(x: detail.midX, y: detail.maxY), in: bounds, layoutDirection: .rightToLeft))
    }

    @Test func detailAndBodyProbeRegionsAreDisjoint() {
        for direction in [LayoutDirection.leftToRight, .rightToLeft] {
            for width in [Theme.Tile.minimumWidth, 200.0, 320.0] {
                let bounds = CGRect(x: 0, y: 0, width: width, height: Theme.Tile.minimumHeight)
                #expect(TileHitRegionLayout.regionsAreDisjoint(in: bounds, layoutDirection: direction))
            }
        }
    }
}
