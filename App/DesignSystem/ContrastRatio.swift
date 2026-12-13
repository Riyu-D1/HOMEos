import Foundation

/// WCAG 2.x contrast analysis for the design tokens.
///
/// The helpers are pure functions over `SRGBColor` so tests can verify exact
/// token pairs — including translucent active fills composited over worst-case
/// wallpaper stops — against the documented ratios and minimums in
/// design-system.md section 5 without rendering views.
///
/// Compositing model: source-over alpha blending performed in linear-light
/// space, which is the physically correct model for the render server's
/// compositing. Wallpaper stops are opaque, so the composite of a tile fill
/// over a stop is fully opaque and its luminance is well-defined.
enum ContrastRatio {

    /// sRGB electro-optical transfer function: gamma-encoded component to
    /// linear-light component.
    static func linearized(_ component: Double) -> Double {
        if component <= 0.04045 {
            return component / 12.92
        }
        return pow((component + 0.055) / 1.055, 2.4)
    }

    /// Inverse of `linearized`: linear-light component to gamma-encoded sRGB.
    static func delinearized(_ component: Double) -> Double {
        if component <= 0.0031308 {
            return component * 12.92
        }
        return 1.055 * pow(component, 1 / 2.4) - 0.055
    }

    /// WCAG relative luminance of an opaque color. For translucent colors,
    /// composite over the intended background first — luminance is only
    /// meaningful for the final opaque result.
    static func relativeLuminance(_ color: SRGBColor) -> Double {
        0.2126 * linearized(color.red)
            + 0.7152 * linearized(color.green)
            + 0.0722 * linearized(color.blue)
    }

    /// WCAG contrast ratio between two opaque colors, in the range 1...21.
    static func ratio(between first: SRGBColor, and second: SRGBColor) -> Double {
        let firstLuminance = relativeLuminance(first)
        let secondLuminance = relativeLuminance(second)
        let lighter = max(firstLuminance, secondLuminance)
        let darker = min(firstLuminance, secondLuminance)
        return (lighter + 0.05) / (darker + 0.05)
    }

    /// Source-over composite of a possibly translucent foreground over an
    /// opaque background, blended in linear-light space and re-encoded to
    /// gamma-encoded sRGB components. The result is opaque.
    static func composite(_ foreground: SRGBColor, overOpaque background: SRGBColor) -> SRGBColor {
        let alpha = min(max(foreground.alpha, 0), 1)
        func blend(_ foregroundComponent: Double, _ backgroundComponent: Double) -> Double {
            let foregroundLinear = linearized(foregroundComponent)
            let backgroundLinear = linearized(backgroundComponent)
            let compositeLinear = alpha * foregroundLinear + (1 - alpha) * backgroundLinear
            return min(max(delinearized(compositeLinear), 0), 1)
        }
        return SRGBColor(
            red: blend(foreground.red, background.red),
            green: blend(foreground.green, background.green),
            blue: blend(foreground.blue, background.blue),
            alpha: 1
        )
    }

    /// The worst-case (lowest) contrast ratio of a foreground color drawn on a
    /// translucent fill, composited over every wallpaper stop of the given
    /// appearance. This models the real active-tile measurement: the fill is
    /// translucent, so the wallpaper participates in the effective background.
    static func worstCaseRatio(
        foreground: SRGBColor,
        translucentFill: SRGBColor,
        appearance: ThemeAppearance
    ) -> Double {
        let stops = Theme.Wallpaper.stopColors.map { $0.resolve(for: appearance) }
        var worst = Double.greatestFiniteMagnitude
        for stop in stops {
            let effectiveBackground = composite(translucentFill, overOpaque: stop)
            worst = min(worst, ratio(between: foreground, and: effectiveBackground))
        }
        return worst
    }
}
