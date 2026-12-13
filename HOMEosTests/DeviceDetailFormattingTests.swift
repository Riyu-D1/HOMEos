import Foundation
import Testing
@testable import HOMEos

/// Pins fixed-locale detail formatting so units and time copy do not depend on
/// the host simulator's locale or time zone.
struct DeviceDetailFormattingTests {
    private var utcGregorian: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private var formatters: DeviceDetailFormatters {
        DeviceDetailFormatters.make(locale: Locale(identifier: "en_GB"), calendar: utcGregorian)
    }

    @Test func percentageAndTemperatureUnitsAreExplicit() {
        #expect(formatters.percent(45) == "45%")
        #expect(formatters.celsius(21.26) == "21.3°C")
    }

    @Test func kelvinUsesGroupedIntegerAndKelvinUnit() {
        #expect(formatters.kelvin(2700) == "2,700 K")
    }

    @Test func powerAndEnergyUnitsAreExplicit() {
        #expect(formatters.watts(12.34) == "12.3 W")
        #expect(formatters.kilowattHours(1.234) == "1.23 kWh")
    }

    @Test func negativeSignalUsesDbmAndPositiveUnknownSignalHasNoInventedUnit() {
        #expect(formatters.decibelMilliwatts(-54) == "-54 dBm")
        #expect(formatters.integer(75) == "75")
    }

    @Test func minuteCopyHandlesSingularAndPlural() {
        #expect(formatters.minuteCount(1) == "1 minute")
        #expect(formatters.minuteCount(45) == "45 minutes")
        #expect(formatters.compactMinutes(45) == "45 min")
    }

    @Test func hueDegreesUseDegreeSymbol() {
        #expect(formatters.degrees(180) == "180°")
    }

    @Test func timeOfDayUsesInjectedCalendarTimeZone() {
        let date = Date(timeIntervalSince1970: 1_000_000_000)
        #expect(formatters.timeOfDay(date) == "01:46")
    }
}
