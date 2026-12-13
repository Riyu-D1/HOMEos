import Foundation
import HomeCore

/// Pure mapping from committed control values to canonical backend commands.
/// Keeping these decisions out of SwiftUI closures makes the exact command
/// contract unit-testable and prevents accidental command streaming or
/// ecosystem-invalid combined writes.
enum DeviceDetailCommandMapper {
    static func power(targetOn: Bool) -> DeviceCommand {
        .setPower(targetOn)
    }

    static func brightness(percent: Int) -> DeviceCommand {
        .setBrightness(percent: percent)
    }

    /// Colour commits deliberately omit HSV brightness/value. Brightness is a
    /// separate capability control in the owner design. Important backend
    /// caveat discovered while implementing this branch: `HiveAdapter`
    /// currently substitutes `brightness ?? 100` when building its wire write,
    /// so a nil contract value may not be brightness-preserving on Hive until
    /// that backend behavior is fixed or mediated. This mapper must not hide
    /// that gap by silently inventing a brightness value.
    static func colorHSV(hsv: HSVColorValue, capability: ColorHSVCapability) -> DeviceCommand {
        .setColorHSV(
            hue: hsv.backendHue(maximumHueDegrees: capability.maximumHueDegrees),
            saturation: hsv.backendSaturationPercent(),
            brightness: nil
        )
    }

    /// Colour-temperature commits always leave the optional brightness field
    /// nil. Hive explicitly rejects atomic combined colour-temperature-plus-
    /// brightness writes; even on ecosystems that permit them, the owner design
    /// keeps brightness as a separate control.
    static func colorTemperature(kelvin: Int) -> DeviceCommand {
        .setColorTemperature(kelvin: kelvin, brightness: nil)
    }

    static func thermostatSetpoint(celsius: Double) -> DeviceCommand {
        .setThermostatSetpoint(celsius: celsius)
    }
}
