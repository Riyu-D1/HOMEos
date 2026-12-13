import Testing
@testable import HOMEos

/// Contrast verification for exact token pairs against the ratios documented
/// in design-system.md section 5, plus compositing of translucent active fills
/// over worst-case wallpaper stops. Assertions use the documented ratios and
/// WCAG minimums; the helper implementation is validated independently by
/// round-trip and boundary tests.
struct ContrastTests {

    private func ratio(_ foreground: SRGBColor, _ background: SRGBColor) -> Double {
        ContrastRatio.ratio(between: foreground, and: background)
    }

    // MARK: Helper correctness

    @Test func linearizedRoundTrip() {
        for component in stride(from: 0.0, through: 1.0, by: 0.05) {
            let roundTripped = ContrastRatio.delinearized(ContrastRatio.linearized(component))
            #expect(abs(roundTripped - component) < 0.0001)
        }
    }

    @Test func luminanceBoundaries() {
        #expect(abs(ContrastRatio.relativeLuminance(.black) - 0) < 0.0001)
        #expect(abs(ContrastRatio.relativeLuminance(.white) - 1) < 0.0001)
        // Black on white is the maximum WCAG ratio.
        #expect(abs(ratio(.black, .white) - 21) < 0.01)
        #expect(abs(ratio(.white, .white) - 1) < 0.0001)
    }

    @Test func compositeBoundaries() {
        let background = SRGBColor.verified(hex: "#091724")
        let foreground = SRGBColor.verified(hex: "#A66A00")
        // Fully opaque foreground replaces the background exactly.
        let opaque = ContrastRatio.composite(foreground.withAlpha(1), overOpaque: background)
        #expect(abs(opaque.red - foreground.red) < 0.001)
        #expect(abs(opaque.green - foreground.green) < 0.001)
        #expect(abs(opaque.blue - foreground.blue) < 0.001)
        // Fully transparent foreground leaves the background exactly.
        let transparent = ContrastRatio.composite(foreground.withAlpha(0), overOpaque: background)
        #expect(abs(transparent.red - background.red) < 0.001)
        #expect(abs(transparent.green - background.green) < 0.001)
        #expect(abs(transparent.blue - background.blue) < 0.001)
        // Composites are opaque.
        #expect(opaque.alpha == 1)
        #expect(transparent.alpha == 1)
    }

    // MARK: Documented exact ratios for solid fallback pairs

    @Test func documentedSolidPairRatios() {
        // Values documented in design-system.md section 5; asserted exactly as
        // measured normal-mode contrast with a small rounding tolerance.
        #expect(abs(ratio(Theme.Colors.textPrimary.light, Theme.Colors.surface.light) - 16.68) < 0.01)
        #expect(abs(ratio(Theme.Colors.textSecondary.light, Theme.Colors.tileOffFallback.light) - 5.57) < 0.01)
        #expect(abs(ratio(Theme.Colors.textPrimary.dark, Theme.Colors.surface.dark) - 15.07) < 0.01)
        #expect(abs(ratio(Theme.Colors.textSecondary.dark, Theme.Colors.tileOffFallback.dark) - 7.60) < 0.01)
    }

    @Test func documentedActiveTileReferenceRatios() {
        // On a fully opaque white active-tile reference — the upper reference,
        // since the real active fill is translucent over wallpaper.
        let white = SRGBColor.white
        #expect(abs(ratio(Theme.Colors.tileOnTextPrimary.light, white) - 17.01) < 0.01)
        #expect(abs(ratio(Theme.Colors.tileOnTextSecondary.light, white) - 9.27) < 0.01)
    }

    @Test func documentedAccentRatiosOnWhiteReference() {
        // "The first-column category accents range from about 4.48:1 upward"
        // on a fully opaque white active-tile reference.
        let white = SRGBColor.white
        #expect(abs(ratio(Theme.Accents.lights.onLightSurface, white) - 4.48) < 0.01)
        for accent in Theme.Accents.all {
            #expect(ratio(accent.onLightSurface, white) >= 4.48 - 0.01)
        }
    }

    @Test func documentedDarkAccentRatiosOnOffFallback() {
        // "Dark-surface category-accent variants are at least about 6.21:1
        // against tileOffFallback."
        let darkFallback = Theme.Colors.tileOffFallback.dark
        for accent in Theme.Accents.all {
            #expect(ratio(accent.onDarkSurface, darkFallback) >= 6.21 - 0.02)
        }
        // The minimum is real: the cooling/security variant measures ≈ 6.21.
        #expect(abs(ratio(Theme.Accents.climateCooling.onDarkSurface, darkFallback) - 6.21) < 0.02)
    }

    // MARK: Essential-text minimums on neutral surfaces

    @Test func essentialTextExceedsWCAGNormalTextMinimum() {
        // 4.5:1 for essential text in both appearances on their surfaces.
        #expect(ratio(Theme.Colors.textPrimary.light, Theme.Colors.surface.light) >= 4.5)
        #expect(ratio(Theme.Colors.textSecondary.light, Theme.Colors.tileOffFallback.light) >= 4.5)
        #expect(ratio(Theme.Colors.textPrimary.dark, Theme.Colors.surface.dark) >= 4.5)
        #expect(ratio(Theme.Colors.textSecondary.dark, Theme.Colors.tileOffFallback.dark) >= 4.5)
    }

    // MARK: Increased-contrast variant measurements

    @Test func strengthenedLightSecondaryTextMeetsEnhancedLegibilityTarget() {
        // The deliberately strengthened light increased-contrast variant hits
        // the 7:1 enhanced target on the opaque off-tile fallback — the
        // surface it renders on under Increase Contrast — measuring ≈ 7.39:1.
        let strengthened = Theme.Colors.textSecondary.lightIncreasedContrast
        let measured = ratio(strengthened, Theme.Colors.tileOffFallback.light)
        #expect(measured >= 7.0)
        #expect(abs(measured - 7.39) < 0.02)
        // The offline/stale token shares the strengthened variant.
        #expect(Theme.StateColors.offlineStale.lightIncreasedContrast == strengthened)
        #expect(ratio(Theme.StateColors.offlineStale.lightIncreasedContrast, Theme.Colors.tileOffFallback.light) >= 7.0)
    }

    @Test func unchangedDarkSecondaryAlreadyMeetsEnhancedTarget() {
        // Justifies the deliberate same-value serialization: the dark
        // increased-contrast variant needs no strengthening.
        #expect(ratio(Theme.Colors.textSecondary.darkIncreasedContrast, Theme.Colors.tileOffFallback.dark) >= 7.0)
        #expect(ratio(Theme.Colors.textPrimary.lightIncreasedContrast, Theme.Colors.surface.light) >= 7.0)
        #expect(ratio(Theme.Colors.textPrimary.darkIncreasedContrast, Theme.Colors.surface.dark) >= 7.0)
    }

    @Test func pressedOpaqueFallbackKeepsActiveTextLegible() {
        // The pressed active opaque fallback must keep the active-tile text
        // tokens comfortably legible — it measures above 12:1 in both
        // appearances against the dark active-tile text.
        for appearance in [ThemeAppearance.light, .dark] {
            let fill = Theme.Colors.tileOnPressedOpaqueFallback.resolve(for: appearance)
            #expect(ratio(Theme.Colors.tileOnTextPrimary.light, fill) >= 12.0)
            #expect(ratio(Theme.Colors.tileOnTextSecondary.light, fill) >= 4.5)
        }
    }

    @Test func pressedOpaqueFallbackIsVisiblyDistinctFromUnpressedWhite() {
        // Quantify the press-feedback distinction: the luminance difference
        // between the unpressed opaque white and the pressed fallback is far
        // beyond perceptibility thresholds in both appearances.
        for appearance in [ThemeAppearance.light, .dark] {
            let fill = Theme.Colors.tileOnPressedOpaqueFallback.resolve(for: appearance)
            let luminanceDrop = 1.0 - ContrastRatio.relativeLuminance(fill)
            #expect(luminanceDrop >= 0.15, "pressed fallback must be clearly dimmed from opaque white")
        }
    }

    // MARK: Composited translucent active fills over worst-case wallpaper

    @Test func activeTileTextOverWorstCaseWallpaperComposite() {
        // The real active fill is translucent, so the wallpaper participates.
        // Essential words must keep at least the WCAG 4.5:1 normal-text
        // minimum even over the worst actual composite, in both appearances.
        for appearance in [ThemeAppearance.light, .dark] {
            let fill = Theme.Colors.tileOnFill.resolve(for: appearance)
            let primaryWorst = ContrastRatio.worstCaseRatio(
                foreground: Theme.Colors.tileOnTextPrimary.resolve(for: appearance),
                translucentFill: fill,
                appearance: appearance
            )
            let secondaryWorst = ContrastRatio.worstCaseRatio(
                foreground: Theme.Colors.tileOnTextSecondary.resolve(for: appearance),
                translucentFill: fill,
                appearance: appearance
            )
            #expect(primaryWorst >= 4.5)
            #expect(secondaryWorst >= 4.5)
        }
    }

    @Test func pressedActiveTileTextOverWorstCaseWallpaperComposite() {
        // The pressed fill is more translucent than the resting fill, so it is
        // the true worst case for active-tile text compositing.
        for appearance in [ThemeAppearance.light, .dark] {
            let fill = Theme.Colors.tileOnPressed.resolve(for: appearance)
            let primaryWorst = ContrastRatio.worstCaseRatio(
                foreground: Theme.Colors.tileOnTextPrimary.resolve(for: appearance),
                translucentFill: fill,
                appearance: appearance
            )
            let secondaryWorst = ContrastRatio.worstCaseRatio(
                foreground: Theme.Colors.tileOnTextSecondary.resolve(for: appearance),
                translucentFill: fill,
                appearance: appearance
            )
            #expect(primaryWorst >= 4.5)
            #expect(secondaryWorst >= 4.5)
        }
    }

    @Test func categoryAccentsMeasureAtLeastThreeToOneOverWorstActiveComposite() {
        // "On the translucent bright tile they must still measure at least
        // 3:1 over the worst actual composite." Accents on the bright active
        // tile use the first-column variant in both appearances.
        for appearance in [ThemeAppearance.light, .dark] {
            let fill = Theme.Colors.tileOnFill.resolve(for: appearance)
            for accent in Theme.Accents.all {
                let worst = ContrastRatio.worstCaseRatio(
                    foreground: accent.onLightSurface,
                    translucentFill: fill,
                    appearance: appearance
                )
                #expect(worst >= 3.0)
            }
        }
    }

    @Test func stateColorsKeepCueContrastOnNeutralSurfaces() {
        // State colors are paired cues on neutral surfaces; they must remain
        // clearly visible (3:1 non-text minimum) in both appearances.
        for stateColor in Theme.StateColors.all {
            #expect(ratio(stateColor.light, Theme.Colors.surface.light) >= 3.0)
            #expect(ratio(stateColor.dark, Theme.Colors.surface.dark) >= 3.0)
            #expect(ratio(stateColor.light, Theme.Colors.tileOffFallback.light) >= 3.0)
            #expect(ratio(stateColor.dark, Theme.Colors.tileOffFallback.dark) >= 3.0)
        }
    }
}
