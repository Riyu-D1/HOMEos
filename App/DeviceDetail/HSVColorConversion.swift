import SwiftUI
import UIKit

/// Gamma-encoded RGB components in the 0...1 range used purely as a colour
/// conversion interchange type. This is deliberately separate from the design
/// system's `SRGBColor` token type: these values are device colour payloads,
/// not theme colours.
struct HSVRGBColor: Equatable, Sendable {
    var red: Double
    var green: Double
    var blue: Double

    init(red: Double, green: Double, blue: Double) {
        self.red = min(max(red, 0), 1)
        self.green = min(max(green, 0), 1)
        self.blue = min(max(blue, 0), 1)
    }
}

/// Accurate HSV/HSB conversion helpers for the backend integer contract:
///
/// - hue is an integer degree in `0...maximumHueDegrees` (normally 360);
/// - saturation is an integer percentage in `0...100`;
/// - HSV brightness/value is an integer percentage in `0...100` when present.
///
/// Internally saturation and brightness are unit intervals. Hue is circular;
/// the documented endpoint 360° is equivalent to 0° for colour conversion.
struct HSVColorValue: Equatable, Sendable {
    /// Circular hue in degrees, normalized into `0..<360` internally.
    var hueDegrees: Double
    /// Saturation as a unit interval (`saturationPercent / 100`).
    var saturation: Double
    /// HSV brightness/value as a unit interval (`brightnessPercent / 100`).
    var brightness: Double

    init(hueDegrees: Double, saturation: Double, brightness: Double) {
        self.hueDegrees = Self.normalizedHue(hueDegrees)
        self.saturation = min(max(saturation, 0), 1)
        self.brightness = min(max(brightness, 0), 1)
    }

    /// Converts backend integer HSV state into the normalized unit-interval
    /// representation. A missing brightness means full value for display of
    /// hue/saturation only; command generation deliberately leaves brightness
    /// out unless callers explicitly include it.
    static func fromBackend(
        hueDegrees: Int,
        saturationPercent: Int,
        brightnessPercent: Int? = nil
    ) -> HSVColorValue {
        HSVColorValue(
            hueDegrees: Double(hueDegrees),
            saturation: Double(min(max(saturationPercent, 0), 100)) / 100,
            brightness: Double(min(max(brightnessPercent ?? 100, 0), 100)) / 100
        )
    }

    /// Converts normalized HSV to gamma-encoded sRGB components using the
    /// standard HSV/HSB sector calculation.
    func rgb() -> HSVRGBColor {
        let h = hueDegrees / 60
        let chroma = brightness * saturation
        let x = chroma * (1 - abs(h.truncatingRemainder(dividingBy: 2) - 1))
        let match = brightness - chroma

        let redPrime: Double
        let greenPrime: Double
        let bluePrime: Double
        switch h {
        case 0..<1:
            (redPrime, greenPrime, bluePrime) = (chroma, x, 0)
        case 1..<2:
            (redPrime, greenPrime, bluePrime) = (x, chroma, 0)
        case 2..<3:
            (redPrime, greenPrime, bluePrime) = (0, chroma, x)
        case 3..<4:
            (redPrime, greenPrime, bluePrime) = (0, x, chroma)
        case 4..<5:
            (redPrime, greenPrime, bluePrime) = (x, 0, chroma)
        default:
            (redPrime, greenPrime, bluePrime) = (chroma, 0, x)
        }

        return HSVRGBColor(
            red: redPrime + match,
            green: greenPrime + match,
            blue: bluePrime + match
        )
    }

    /// Converts gamma-encoded sRGB components to HSV using the standard
    /// inverse calculation. Neutral greys have hue and saturation zero.
    static func fromRGB(_ rgb: HSVRGBColor) -> HSVColorValue {
        let maximum = max(rgb.red, rgb.green, rgb.blue)
        let minimum = min(rgb.red, rgb.green, rgb.blue)
        let delta = maximum - minimum
        let brightness = maximum
        let saturation = maximum == 0 ? 0 : delta / maximum

        let hue: Double
        if delta == 0 {
            hue = 0
        } else if maximum == rgb.red {
            hue = 60 * (((rgb.green - rgb.blue) / delta).truncatingRemainder(dividingBy: 6))
        } else if maximum == rgb.green {
            hue = 60 * ((rgb.blue - rgb.red) / delta + 2)
        } else {
            hue = 60 * ((rgb.red - rgb.green) / delta + 4)
        }

        return HSVColorValue(
            hueDegrees: hue < 0 ? hue + 360 : hue,
            saturation: saturation,
            brightness: brightness
        )
    }

    /// Rounded backend integer hue, clamped to the capability's maximum. The
    /// backend contract uses inclusive integer ranges; non-circular maximums
    /// below 360 are clamped rather than extrapolated.
    func backendHue(maximumHueDegrees: Int = 360) -> Int {
        let maximum = max(0, maximumHueDegrees)
        return min(max(Int(hueDegrees.rounded()), 0), maximum)
    }

    /// Rounded backend integer saturation in the required 0...100 percent
    /// contract.
    func backendSaturationPercent() -> Int {
        min(max(Int((saturation * 100).rounded()), 0), 100)
    }

    /// Rounded backend integer HSV brightness/value in the 0...100 percent
    /// contract. Callers choose whether to include it in a command; colour-only
    /// commits intentionally leave brightness nil.
    func backendBrightnessPercent() -> Int {
        min(max(Int((brightness * 100).rounded()), 0), 100)
    }

    private static func normalizedHue(_ hue: Double) -> Double {
        guard hue.isFinite else { return 0 }
        let remainder = hue.truncatingRemainder(dividingBy: 360)
        return remainder < 0 ? remainder + 360 : remainder
    }
}

extension HSVColorValue {
    /// UIKit HSB uses the same normalized hue/saturation/value semantics as
    /// the backend conversion helper.
    var uiColor: UIColor {
        UIColor(
            hue: CGFloat(hueDegrees / 360),
            saturation: CGFloat(saturation),
            brightness: CGFloat(brightness),
            alpha: 1
        )
    }

    var swiftUIColor: Color {
        Color(uiColor: uiColor)
    }

    init?(uiColor: UIColor) {
        var hue: CGFloat = 0
        var saturation: CGFloat = 0
        var brightness: CGFloat = 0
        var alpha: CGFloat = 0
        guard uiColor.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha) else {
            return nil
        }
        self.init(
            hueDegrees: Double(hue) * 360,
            saturation: Double(saturation),
            brightness: Double(brightness)
        )
    }
}
