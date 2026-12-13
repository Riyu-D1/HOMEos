import SwiftUI
import UIKit

/// Light/dark appearance input for theme resolution.
///
/// This pure mirror of `ColorScheme` keeps the token-resolution logic testable
/// without rendering SwiftUI views.
enum ThemeAppearance: String, Equatable, Sendable {
    case light
    case dark

    init(colorScheme: ColorScheme) {
        switch colorScheme {
        case .dark:
            self = .dark
        case .light:
            self = .light
        @unknown default:
            self = .light
        }
    }
}

/// An sRGB color with explicit gamma-encoded components in the 0...1 range.
///
/// Components are stored exactly as documented in the design groundwork so
/// unit tests can compare token values precisely.
struct SRGBColor: Equatable, Sendable {
    var red: Double
    var green: Double
    var blue: Double
    var alpha: Double

    init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    /// Creates a color from a `#RRGGBB` hexadecimal string, as used throughout
    /// the design groundwork. Returns nil when the string is malformed; token
    /// definitions use force-unwrapped verified literals while tests pin the
    /// exact resulting components.
    init?(hex: String, alpha: Double = 1) {
        var text = hex
        if text.hasPrefix("#") {
            text.removeFirst()
        }
        guard text.count == 6, let value = UInt32(text, radix: 16) else {
            return nil
        }
        self.init(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255,
            alpha: alpha
        )
    }

    static func verified(hex: String, alpha: Double = 1) -> SRGBColor {
        guard let color = SRGBColor(hex: hex, alpha: alpha) else {
            preconditionFailure("Invalid design token hex literal: \(hex)")
        }
        return color
    }

    static let white = SRGBColor(red: 1, green: 1, blue: 1)
    static let black = SRGBColor(red: 0, green: 0, blue: 0)

    func withAlpha(_ alpha: Double) -> SRGBColor {
        SRGBColor(red: red, green: green, blue: blue, alpha: alpha)
    }
}

/// A color token with explicit light and dark values.
///
/// iPadOS-15-safe reusable color resolution: rather than relying on asset
/// catalog compilation or post-iOS-15 APIs, every token serializes its exact
/// light/dark sRGB values and resolves through `UIColor(dynamicProvider:)`
/// (iOS 13+) at the SwiftUI/UIKit boundary. Resolution itself is a pure
/// function of `ThemeAppearance`, so unit tests verify dynamic behavior
/// without a run loop.
struct DynamicColorValue: Equatable, Sendable {
    var light: SRGBColor
    var dark: SRGBColor

    init(light: SRGBColor, dark: SRGBColor) {
        self.light = light
        self.dark = dark
    }

    init(lightHex: String, darkHex: String, lightAlpha: Double = 1, darkAlpha: Double = 1) {
        self.init(
            light: .verified(hex: lightHex, alpha: lightAlpha),
            dark: .verified(hex: darkHex, alpha: darkAlpha)
        )
    }

    /// A token with a single value in both appearances, such as the bright
    /// active-tile text colors.
    init(uniformHex: String, alpha: Double = 1) {
        let color = SRGBColor.verified(hex: uniformHex, alpha: alpha)
        self.init(light: color, dark: color)
    }

    func resolve(for appearance: ThemeAppearance) -> SRGBColor {
        switch appearance {
        case .light: return light
        case .dark: return dark
        }
    }

    /// Dynamic UIKit color backed by the explicit light/dark values.
    /// `UIColor(dynamicProvider:)` is available since iOS 13 and is the
    /// supported iPadOS 15 resolution path.
    var uiColor: UIColor {
        let light = self.light
        let dark = self.dark
        return UIColor { traits in
            let resolved = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(
                red: CGFloat(resolved.red),
                green: CGFloat(resolved.green),
                blue: CGFloat(resolved.blue),
                alpha: CGFloat(resolved.alpha)
            )
        }
    }

    /// SwiftUI color backed by the same dynamic provider.
    var color: Color {
        Color(uiColor: uiColor)
    }
}

extension SRGBColor {
    var uiColor: UIColor {
        UIColor(
            red: CGFloat(red),
            green: CGFloat(green),
            blue: CGFloat(blue),
            alpha: CGFloat(alpha)
        )
    }

    var color: Color {
        Color(uiColor: uiColor)
    }
}
