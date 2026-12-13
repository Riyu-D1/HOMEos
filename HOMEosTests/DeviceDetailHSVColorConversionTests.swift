import Testing
@testable import HOMEos

/// Verifies accurate HSV/HSB ↔ sRGB conversion and the backend integer
/// hue/saturation/brightness contract. These helpers are pure: the SwiftUI
/// ColorPicker is only a compile-tested shell around them.
struct DeviceDetailHSVColorConversionTests {
    private func expectClose(_ actual: Double, _ expected: Double, tolerance: Double = 0.000_001) {
        #expect(abs(actual - expected) <= tolerance)
    }

    private func expectRGB(_ rgb: HSVRGBColor, red: Double, green: Double, blue: Double, tolerance: Double = 0.000_001) {
        expectClose(rgb.red, red, tolerance: tolerance)
        expectClose(rgb.green, green, tolerance: tolerance)
        expectClose(rgb.blue, blue, tolerance: tolerance)
    }

    @Test func primaryColorsConvertExactly() {
        expectRGB(HSVColorValue(hueDegrees: 0, saturation: 1, brightness: 1).rgb(), red: 1, green: 0, blue: 0)
        expectRGB(HSVColorValue(hueDegrees: 120, saturation: 1, brightness: 1).rgb(), red: 0, green: 1, blue: 0)
        expectRGB(HSVColorValue(hueDegrees: 240, saturation: 1, brightness: 1).rgb(), red: 0, green: 0, blue: 1)
    }

    @Test func secondaryColorsConvertExactly() {
        expectRGB(HSVColorValue(hueDegrees: 60, saturation: 1, brightness: 1).rgb(), red: 1, green: 1, blue: 0)
        expectRGB(HSVColorValue(hueDegrees: 180, saturation: 1, brightness: 1).rgb(), red: 0, green: 1, blue: 1)
        expectRGB(HSVColorValue(hueDegrees: 300, saturation: 1, brightness: 1).rgb(), red: 1, green: 0, blue: 1)
    }

    @Test func midSectorColorUsesStandardHSVCalculation() {
        // Hue 30°, saturation 100%, value 100% is orange (1, 0.5, 0).
        expectRGB(
            HSVColorValue(hueDegrees: 30, saturation: 1, brightness: 1).rgb(),
            red: 1,
            green: 0.5,
            blue: 0
        )
    }

    @Test func brightnessScalesAllChannels() {
        expectRGB(
            HSVColorValue(hueDegrees: 120, saturation: 1, brightness: 0.5).rgb(),
            red: 0,
            green: 0.5,
            blue: 0
        )
    }

    @Test func saturationInterpolatesTowardWhiteAtFullBrightness() {
        expectRGB(
            HSVColorValue(hueDegrees: 0, saturation: 0.5, brightness: 1).rgb(),
            red: 1,
            green: 0.5,
            blue: 0.5
        )
    }

    @Test func grayscaleHasZeroHueAndSaturation() {
        let grey = HSVColorValue.fromRGB(HSVRGBColor(red: 0.4, green: 0.4, blue: 0.4))
        #expect(grey.hueDegrees == 0)
        #expect(grey.saturation == 0)
        expectClose(grey.brightness, 0.4)
    }

    @Test func blackHasZeroBrightnessWithoutInventingHue() {
        let black = HSVColorValue.fromRGB(HSVRGBColor(red: 0, green: 0, blue: 0))
        #expect(black.hueDegrees == 0)
        #expect(black.saturation == 0)
        #expect(black.brightness == 0)
    }

    @Test func rgbInverseRecoversArbitraryHSV() {
        let original = HSVColorValue(hueDegrees: 217, saturation: 0.63, brightness: 0.82)
        let roundTripped = HSVColorValue.fromRGB(original.rgb())
        expectClose(roundTripped.hueDegrees, 217, tolerance: 0.000_01)
        expectClose(roundTripped.saturation, 0.63)
        expectClose(roundTripped.brightness, 0.82)
    }

    @Test func backendIntegersConvertToUnitIntervalsExactly() {
        let color = HSVColorValue.fromBackend(hueDegrees: 217, saturationPercent: 64, brightnessPercent: 82)
        #expect(color.hueDegrees == 217)
        #expect(color.saturation == 0.64)
        #expect(color.brightness == 0.82)
    }

    @Test func backendIntegerRoundTripUsesNearestIntegers() {
        let original = HSVColorValue.fromBackend(hueDegrees: 217, saturationPercent: 64, brightnessPercent: 82)
        let roundTripped = HSVColorValue.fromRGB(original.rgb())
        #expect(roundTripped.backendHue() == 217)
        #expect(roundTripped.backendSaturationPercent() == 64)
        #expect(roundTripped.backendBrightnessPercent() == 82)
    }

    @Test func hueIsCircularAtDocumentedEndpoint() {
        #expect(HSVColorValue(hueDegrees: 360, saturation: 1, brightness: 1).hueDegrees == 0)
        expectRGB(
            HSVColorValue(hueDegrees: 360, saturation: 1, brightness: 1).rgb(),
            red: 1,
            green: 0,
            blue: 0
        )
        #expect(HSVColorValue(hueDegrees: -60, saturation: 1, brightness: 1).hueDegrees == 300)
    }

    @Test func backendHueClampsToCapabilityMaximum() {
        let color = HSVColorValue(hueDegrees: 359.6, saturation: 1, brightness: 1)
        // Internally this rounds to the circular endpoint red; a lower custom
        // backend maximum is respected rather than producing an invalid value.
        #expect(color.backendHue(maximumHueDegrees: 180) == 180)
        #expect(color.backendHue(maximumHueDegrees: 360) == 360)
    }

    @Test func saturationAndBrightnessAreClampedToValidIntervals() {
        let color = HSVColorValue(hueDegrees: 120, saturation: 2, brightness: -1)
        #expect(color.saturation == 1)
        #expect(color.brightness == 0)

        let backend = HSVColorValue.fromBackend(hueDegrees: 120, saturationPercent: 140, brightnessPercent: -5)
        #expect(backend.backendSaturationPercent() == 100)
        #expect(backend.backendBrightnessPercent() == 0)
    }

    @Test func sectorBoundariesDoNotDriftIntoNeighbouringColors() {
        for hue in stride(from: 0.0, through: 330.0, by: 30.0) {
            let original = HSVColorValue(hueDegrees: hue, saturation: 0.72, brightness: 0.91)
            let roundTripped = HSVColorValue.fromRGB(original.rgb())
            expectClose(roundTripped.hueDegrees, hue, tolerance: 0.000_01)
            expectClose(roundTripped.saturation, 0.72)
            expectClose(roundTripped.brightness, 0.91)
        }
    }
}
