import Testing
import CoreGraphics
@testable import HOMEos

/// Pins the exact owner-mandated layout, spacing, radii, hit-target, tile and
/// motion constants so no view ever needs scattered hard-coded literals.
struct ThemeTokenTests {

    // MARK: Spacing and radii (design-system.md section 4)

    @Test func spacingConstants() {
        #expect(Theme.Spacing.baseGrid == 8)
        #expect(Theme.Spacing.horizontalScreenMargin == 20)
        #expect(Theme.Spacing.tileSpacing == 12)
        #expect(Theme.Spacing.sectionSpacing == 28)
        #expect(Theme.Spacing.tileInternalPadding == 12)
        #expect(Theme.Spacing.headerToContent == 8)
        #expect(Theme.Spacing.controlRow == 12)
        #expect(Theme.Spacing.adjacentControlSeparation == 12)
    }

    @Test func radiusConstants() {
        #expect(Theme.Radius.tile == 18)
        #expect(Theme.Radius.detail == 28)
        #expect(Theme.Radius.pillSlider == 40)
        #expect(Theme.Radius.button == 12)
    }

    @Test func hitTargetAndTileMetrics() {
        #expect(Theme.HitTarget.minimum == 44)
        #expect(Theme.Tile.minimumWidth == 168)
        #expect(Theme.Tile.minimumHeight == 124)
        #expect(Theme.Tile.preferredLandscapeColumns == 4)
        #expect(Theme.Tile.preferredPortraitColumns == 3)
        #expect(Theme.Tile.symbolSize == 22)
        #expect(Theme.Detail.symbolSize == 32)
    }

    @Test func pillSliderMetrics() {
        #expect(Theme.PillSlider.height == 64)
        #expect(Theme.PillSlider.horizontalInset == 16)
        #expect(Theme.PillSlider.symbolSize == 32)
        #expect(Theme.PillSlider.minimumWidth == 280)
        #expect(Theme.Radius.pillSlider == 40)
    }

    @Test func borderWidths() {
        #expect(Theme.Border.hairlineWidth == 0.5)
        #expect(Theme.Border.increaseContrastWidth == 1)
    }

    // MARK: Motion (design-system.md section 10)

    @Test func exactMotionConstants() {
        #expect(Theme.Motion.pressDuration == 0.2)
        #expect(Theme.Motion.pressScale == 0.98)
        #expect(Theme.Motion.crossFadeMinimumDuration == 0.12)
        #expect(Theme.Motion.crossFadeMaximumDuration == 0.16)
        #expect(Theme.Motion.confirmationMaximumDuration == 0.2)
        #expect(Theme.Motion.reducedMotionMaximumFadeDuration == 0.1)
    }

    @Test func motionOrderingConstraints() {
        // Cross-fades are a bounded 120–160 ms range.
        #expect(Theme.Motion.crossFadeMinimumDuration <= Theme.Motion.crossFadeMaximumDuration)
        // Reduced-motion fades never exceed the 100 ms cap.
        #expect(Theme.Motion.reducedMotionMaximumFadeDuration <= 0.1)
        // No feedback motion exceeds the confirmation ceiling.
        #expect(Theme.Motion.pressDuration <= Theme.Motion.confirmationMaximumDuration)
    }

    // MARK: Category accent token presence (design-system.md section 5)

    @Test func categoryAccentTokensPresent() {
        #expect(Theme.Accents.lights.onLightSurface == SRGBColor.verified(hex: "#A66A00"))
        #expect(Theme.Accents.lights.onDarkSurface == SRGBColor.verified(hex: "#FFC640"))
        #expect(Theme.Accents.climateHeating.onLightSurface == SRGBColor.verified(hex: "#B05100"))
        #expect(Theme.Accents.climateHeating.onDarkSurface == SRGBColor.verified(hex: "#FF9F0A"))
        #expect(Theme.Accents.climateCooling.onLightSurface == SRGBColor.verified(hex: "#0057B8"))
        #expect(Theme.Accents.climateCooling.onDarkSurface == SRGBColor.verified(hex: "#64A7FF"))
        #expect(Theme.Accents.securityCamera.onLightSurface == SRGBColor.verified(hex: "#0057B8"))
        #expect(Theme.Accents.securityCamera.onDarkSurface == SRGBColor.verified(hex: "#64A7FF"))
        #expect(Theme.Accents.plugs.onLightSurface == SRGBColor.verified(hex: "#00736A"))
        #expect(Theme.Accents.plugs.onDarkSurface == SRGBColor.verified(hex: "#30C7B7"))
        #expect(Theme.Accents.neutral.onLightSurface == SRGBColor.verified(hex: "#5C5A55"))
        #expect(Theme.Accents.neutral.onDarkSurface == SRGBColor.verified(hex: "#B8B7AF"))
    }

    @Test func categoryAccentCatalogIsComplete() {
        // The six documented categories: lights, climate heating, climate
        // cooling, security/camera, plugs/teal and neutral.
        #expect(Theme.Accents.all.count == 6)
        for accent in Theme.Accents.all {
            #expect(accent.onLightSurface.alpha == 1)
            #expect(accent.onDarkSurface.alpha == 1)
        }
    }

    // MARK: Semantic state token presence

    @Test func semanticStateTokensPresent() {
        #expect(Theme.StateColors.warning.light == SRGBColor.verified(hex: "#9A4E00"))
        #expect(Theme.StateColors.warning.dark == SRGBColor.verified(hex: "#FF9F0A"))
        #expect(Theme.StateColors.critical.light == SRGBColor.verified(hex: "#C40010"))
        #expect(Theme.StateColors.critical.dark == SRGBColor.verified(hex: "#FF6961"))
        #expect(Theme.StateColors.offlineStale.light == SRGBColor.verified(hex: "#5C5A55"))
        #expect(Theme.StateColors.offlineStale.dark == SRGBColor.verified(hex: "#B8B7AF"))
        #expect(Theme.StateColors.success.light == SRGBColor.verified(hex: "#1E7B34"))
        #expect(Theme.StateColors.success.dark == SRGBColor.verified(hex: "#35C759"))
        #expect(Theme.StateColors.all.count == 4)
    }

    // MARK: Wallpaper tokens

    @Test func wallpaperTokensPresent() {
        #expect(Theme.Colors.wallpaperTop.light == SRGBColor.verified(hex: "#DCE9F5"))
        #expect(Theme.Colors.wallpaperTop.dark == SRGBColor.verified(hex: "#091724"))
        #expect(Theme.Colors.wallpaperMiddle.light == SRGBColor.verified(hex: "#F4EFE7"))
        #expect(Theme.Colors.wallpaperMiddle.dark == SRGBColor.verified(hex: "#111925"))
        #expect(Theme.Colors.wallpaperBottom.light == SRGBColor.verified(hex: "#EADFD2"))
        #expect(Theme.Colors.wallpaperBottom.dark == SRGBColor.verified(hex: "#231B17"))
    }

    @Test func wallpaperGradientIsStaticThreeStop() {
        // Every built-in wallpaper is exactly three stops; the default keeps
        // the documented colours. `stopColors` spans all options so contrast
        // checks cover whichever wallpaper the owner picks.
        for option in Theme.Wallpaper.Option.allCases {
            #expect(option.stops.map(\.location) == [0.0, 0.5, 1.0])
        }
        #expect(Theme.Wallpaper.stopColors.count == 3 * Theme.Wallpaper.Option.allCases.count)
        let locations = Theme.Wallpaper.stops.map(\.location)
        #expect(locations == [0.0, 0.5, 1.0])
        #expect(Theme.Wallpaper.stops[0].color == Theme.Colors.wallpaperTop)
        #expect(Theme.Wallpaper.stops[1].color == Theme.Colors.wallpaperMiddle)
        #expect(Theme.Wallpaper.stops[2].color == Theme.Colors.wallpaperBottom)
    }
}
