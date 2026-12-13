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

    @Test func themeAppearanceMirrorsColorScheme() {
        #expect(ThemeAppearance(colorScheme: .light) == .light)
        #expect(ThemeAppearance(colorScheme: .dark) == .dark)
    }
}
