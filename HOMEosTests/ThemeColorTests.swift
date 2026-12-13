import Testing
import SwiftUI
import UIKit
@testable import HOMEos

/// Verifies dynamic light/dark token resolution: explicit serialized values
/// resolve correctly per appearance, both in the pure model and through the
/// iPadOS-15-safe `UIColor(dynamicProvider:)` path.
struct ThemeColorTests {

    // MARK: Hex serialization

    @Test func hexParsingProducesExactSRGBComponents() {
        let color = SRGBColor.verified(hex: "#DCE9F5")
        #expect(abs(color.red - 0xDC / 255) < 0.0001)
        #expect(abs(color.green - 0xE9 / 255) < 0.0001)
        #expect(abs(color.blue - 0xF5 / 255) < 0.0001)
        #expect(color.alpha == 1)
    }

    @Test func hexParsingRejectsMalformedInput() {
        #expect(SRGBColor(hex: "") == nil)
        #expect(SRGBColor(hex: "#FFF") == nil)
        #expect(SRGBColor(hex: "notacolor") == nil)
        #expect(SRGBColor(hex: "#GG0000") == nil)
    }

    // MARK: Pure dynamic resolution

    @Test func lightAndDarkResolutionUsesExplicitValues() {
        let token = Theme.Colors.textPrimary
        #expect(token.resolve(for: .light) == SRGBColor.verified(hex: "#1D1D1F"))
        #expect(token.resolve(for: .dark) == SRGBColor.verified(hex: "#F2F1EC"))

        let secondary = Theme.Colors.textSecondary
        #expect(secondary.resolve(for: .light) == SRGBColor.verified(hex: "#5C5A55"))
        #expect(secondary.resolve(for: .dark) == SRGBColor.verified(hex: "#B8B7AF"))
    }

    @Test func surfaceAndSeparatorResolution() {
        #expect(Theme.Colors.surface.resolve(for: .light) == SRGBColor.verified(hex: "#FFFEFA"))
        #expect(Theme.Colors.surface.resolve(for: .dark) == SRGBColor.verified(hex: "#1B1C1F"))
        #expect(Theme.Colors.separator.resolve(for: .light) == SRGBColor.verified(hex: "#CFCBC2"))
        #expect(Theme.Colors.separator.resolve(for: .dark) == SRGBColor.verified(hex: "#3B3C41"))
    }

    @Test func tileTokenResolution() {
        // Translucent active fills with exact documented alphas.
        let onFill = Theme.Colors.tileOnFill
        #expect(onFill.light.alpha == 0.92)
        #expect(onFill.dark.alpha == 0.88)
        #expect(onFill.light.red == 1 && onFill.light.green == 1 && onFill.light.blue == 1)

        let onPressed = Theme.Colors.tileOnPressed
        #expect(onPressed.light.alpha == 0.78)
        #expect(onPressed.dark.alpha == 0.72)

        // Active-tile text is deliberately dark in both appearances.
        #expect(Theme.Colors.tileOnTextPrimary.light == Theme.Colors.tileOnTextPrimary.dark)
        #expect(Theme.Colors.tileOnTextPrimary.light == SRGBColor.verified(hex: "#1C1C1E"))
        #expect(Theme.Colors.tileOnTextSecondary.light == SRGBColor.verified(hex: "#4A4740"))

        // Borders.
        #expect(Theme.Colors.tileOnBorder.light.alpha == 0.08)
        #expect(Theme.Colors.tileOnBorder.dark.alpha == 0.10)
        #expect(Theme.Colors.tileOffBorder.light.alpha == 0.35)
        #expect(Theme.Colors.tileOffBorder.dark.alpha == 0.45)
        #expect(Theme.Colors.tileOffBorderFullStrength.light.alpha == 1)
        #expect(Theme.Colors.tileOffBorderFullStrength.light == SRGBColor.verified(hex: "#87837B"))
        #expect(Theme.Colors.tileOffBorderFullStrength.dark == SRGBColor.verified(hex: "#736E64"))

        // Opaque fallbacks.
        #expect(Theme.Colors.tileOffFallback.resolve(for: .light) == SRGBColor.verified(hex: "#E9E7E1"))
        #expect(Theme.Colors.tileOffFallback.resolve(for: .dark) == SRGBColor.verified(hex: "#242529"))
        #expect(Theme.Colors.tileOffPressedFallback.resolve(for: .light) == SRGBColor.verified(hex: "#DFDCD6"))
        #expect(Theme.Colors.tileOffPressedFallback.resolve(for: .dark) == SRGBColor.verified(hex: "#2B2C31"))
    }

    // MARK: Increased-contrast variants (design-system.md section 5)

    @Test func increasedContrastVariantsResolveIndependently() {
        let token = Theme.Colors.textSecondary
        // Normal resolution preserves the exact owner-mandated values…
        #expect(token.resolve(for: .light) == SRGBColor.verified(hex: "#5C5A55"))
        #expect(token.resolve(for: .dark) == SRGBColor.verified(hex: "#B8B7AF"))
        // …while the increased-contrast environment genuinely resolves the
        // strengthened light variant rather than being silently ignored.
        #expect(token.resolve(for: .light, increaseContrast: true) == SRGBColor.verified(hex: "#4A4844"))
        // Dark already measures 7.60:1 and deliberately serializes unchanged.
        #expect(token.resolve(for: .dark, increaseContrast: true) == SRGBColor.verified(hex: "#B8B7AF"))
    }

    @Test func offlineStaleSharesStrengthenedLightVariant() {
        let token = Theme.StateColors.offlineStale
        #expect(token.resolve(for: .light) == SRGBColor.verified(hex: "#5C5A55"))
        #expect(token.resolve(for: .light, increaseContrast: true) == SRGBColor.verified(hex: "#4A4844"))
        #expect(token.resolve(for: .dark, increaseContrast: true) == SRGBColor.verified(hex: "#B8B7AF"))
    }

    @Test func strengthenedVariantDerivesFromDocumentedHue() {
        // The light increased-contrast variant is the normal hue darkened to
        // 80% intensity in sRGB space: #5C5A55 × 0.8 ≈ #4A4844.
        let normal = Theme.Colors.textSecondary.light
        let strengthened = Theme.Colors.textSecondary.lightIncreasedContrast
        #expect(abs(strengthened.red - normal.red * 0.8) < 0.01)
        #expect(abs(strengthened.green - normal.green * 0.8) < 0.01)
        #expect(abs(strengthened.blue - normal.blue * 0.8) < 0.01)
        // And the normal value itself is never altered.
        #expect(normal == SRGBColor.verified(hex: "#5C5A55"))
    }

    @Test func deliberatelyUnchangedTokensSerializeSameIncreasedContrastValues() {
        // Tokens that either measure at/above the 7:1 enhanced-legibility
        // target already or are non-text cue/fill colors deliberately
        // serialize their normal values as their increased-contrast variants.
        // Fill/border translucency is handled by the TileFillPolicy opaque
        // substitution instead of variant colors.
        let unchanged: [DynamicColorValue] = [
            Theme.Colors.surface,
            Theme.Colors.separator,
            Theme.Colors.textPrimary,
            Theme.Colors.tileOnFill,
            Theme.Colors.tileOnPressed,
            Theme.Colors.tileOnPressedOpaqueFallback,
            Theme.Colors.tileOnTextPrimary,
            Theme.Colors.tileOnTextSecondary,
            Theme.Colors.tileOnBorder,
            Theme.Colors.tileOffBorder,
            Theme.Colors.tileOffBorderFullStrength,
            Theme.Colors.tileOffFallback,
            Theme.Colors.tileOffPressedFallback,
            Theme.StateColors.warning,
            Theme.StateColors.critical,
            Theme.StateColors.success
        ]
        for token in unchanged {
            #expect(token.lightIncreasedContrast == token.light)
            #expect(token.darkIncreasedContrast == token.dark)
        }
    }

    @Test func everyTokenHasAllFourVariantsSerialized() {
        // Structural guarantee: no token may resolve increased contrast by
        // accident of a missing variant — all four values exist and are
        // in-range. (Whether they differ is a per-token documented decision.)
        let tokens: [DynamicColorValue] = [
            Theme.Colors.textPrimary,
            Theme.Colors.textSecondary,
            Theme.Colors.surface,
            Theme.Colors.separator,
            Theme.Colors.tileOnFill,
            Theme.Colors.tileOnPressedOpaqueFallback,
            Theme.Colors.tileOffFallback,
            Theme.StateColors.warning,
            Theme.StateColors.offlineStale
        ]
        for token in tokens {
            for variant in [token.light, token.dark, token.lightIncreasedContrast, token.darkIncreasedContrast] {
                #expect((0...1).contains(variant.red))
                #expect((0...1).contains(variant.green))
                #expect((0...1).contains(variant.blue))
                #expect((0...1).contains(variant.alpha))
            }
        }
    }

    @Test func pressedActiveOpaqueFallbackMatchesPressedAlphaSemantics() {
        // Derivation: the pressed fill's exact white contribution composited
        // over a black reference — luminance matches the pressed alpha
        // (0.78/0.72) within hex rounding, and the dark value additionally
        // matches the measured composite over the darkest dark wallpaper stop.
        let token = Theme.Colors.tileOnPressedOpaqueFallback
        #expect(token.light == SRGBColor.verified(hex: "#E5E5E5"))
        #expect(token.dark == SRGBColor.verified(hex: "#DDDDDD"))
        #expect(token.light.alpha == 1)
        #expect(token.dark.alpha == 1)
        // Solidly dimmed from opaque white in both appearances: visible press
        // feedback without motion or translucency.
        #expect(token.light.red <= 0.91)
        #expect(token.dark.red <= 0.88)
        // And luminance approximates the pressed alpha semantics.
        #expect(abs(ContrastRatio.relativeLuminance(token.light) - 0.78) < 0.02)
        #expect(abs(ContrastRatio.relativeLuminance(token.dark) - 0.72) < 0.02)
    }

    // MARK: UIKit dynamic provider resolution (iPadOS 15 path)

    @Test func uiColorDynamicProviderResolvesPerTraitCollection() throws {
        let token = Theme.Colors.textPrimary
        let dynamic = token.uiColor

        let lightTraits = UITraitCollection(userInterfaceStyle: .light)
        let darkTraits = UITraitCollection(userInterfaceStyle: .dark)

        let lightResolved = dynamic.resolvedColor(with: lightTraits)
        let darkResolved = dynamic.resolvedColor(with: darkTraits)

        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0

        #expect(lightResolved.getRed(&red, green: &green, blue: &blue, alpha: &alpha))
        #expect(abs(Double(red) - 0x1D / 255) < 0.01)
        #expect(abs(Double(green) - 0x1D / 255) < 0.01)
        #expect(abs(Double(blue) - 0x1F / 255) < 0.01)

        #expect(darkResolved.getRed(&red, green: &green, blue: &blue, alpha: &alpha))
        #expect(abs(Double(red) - 0xF2 / 255) < 0.01)
        #expect(abs(Double(green) - 0xF1 / 255) < 0.01)
        #expect(abs(Double(blue) - 0xEC / 255) < 0.01)

        // The two appearances genuinely differ: the token is dynamic.
        #expect(lightResolved != darkResolved)
    }

    @Test func uiColorDynamicProviderResolvesIncreasedContrast() throws {
        let token = Theme.Colors.textSecondary
        let dynamic = token.uiColor

        func resolvedRed(style: UIUserInterfaceStyle, contrast: UIAccessibilityContrast) -> Double {
            let traits = UITraitCollection(traitsFrom: [
                UITraitCollection(userInterfaceStyle: style),
                UITraitCollection(accessibilityContrast: contrast)
            ])
            let resolved = dynamic.resolvedColor(with: traits)
            var red: CGFloat = 0
            var green: CGFloat = 0
            var blue: CGFloat = 0
            var alpha: CGFloat = 0
            #expect(resolved.getRed(&red, green: &green, blue: &blue, alpha: &alpha))
            return Double(red)
        }

        // Light normal resolves the documented normal value…
        let lightNormal = resolvedRed(style: .light, contrast: .normal)
        #expect(abs(lightNormal - 0x5C / 255) < 0.01)
        // …light high contrast resolves the strengthened variant…
        let lightHigh = resolvedRed(style: .light, contrast: .high)
        #expect(abs(lightHigh - 0x4A / 255) < 0.01)
        #expect(lightHigh != lightNormal)
        // …and dark high contrast deliberately matches dark normal.
        let darkNormal = resolvedRed(style: .dark, contrast: .normal)
        let darkHigh = resolvedRed(style: .dark, contrast: .high)
        #expect(abs(darkNormal - 0xB8 / 255) < 0.01)
        #expect(abs(darkHigh - darkNormal) < 0.001)
    }

    @Test func themeAppearanceMirrorsColorScheme() {
        #expect(ThemeAppearance(colorScheme: .light) == .light)
        #expect(ThemeAppearance(colorScheme: .dark) == .dark)
    }
}
