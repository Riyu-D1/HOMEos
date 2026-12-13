import Foundation

/// Value formatting inputs for the reusable device-detail component.
///
/// The formatters are constructed once and injected into the view instead of
/// being recreated in `body`. Tests can inject fixed-locale formatters while
/// production uses the user's current locale and calendar.
struct DeviceDetailFormatters {
    var percent: (Int) -> String
    var celsius: (Double) -> String
    var kelvin: (Int) -> String
    var watts: (Double) -> String
    var kilowattHours: (Double) -> String
    var decibelMilliwatts: (Int) -> String
    var integer: (Int) -> String
    var compactMinutes: (Int) -> String
    var minuteCount: (Int) -> String
    var degrees: (Int) -> String
    var timeOfDay: (Date) -> String

    static func make(locale: Locale = .current, calendar: Calendar = .current) -> DeviceDetailFormatters {
        let integer = NumberFormatter()
        integer.locale = locale
        integer.numberStyle = .decimal
        integer.maximumFractionDigits = 0

        let oneDecimal = NumberFormatter()
        oneDecimal.locale = locale
        oneDecimal.numberStyle = .decimal
        oneDecimal.minimumFractionDigits = 1
        oneDecimal.maximumFractionDigits = 1

        let energy = NumberFormatter()
        energy.locale = locale
        energy.numberStyle = .decimal
        energy.minimumFractionDigits = 0
        energy.maximumFractionDigits = 2

        let time = DateFormatter()
        time.locale = locale
        time.calendar = calendar
        time.timeZone = calendar.timeZone
        time.dateStyle = .none
        time.timeStyle = .short

        func integerString(_ value: Int) -> String {
            integer.string(from: NSNumber(value: value)) ?? String(value)
        }

        func oneDecimalString(_ value: Double) -> String {
            oneDecimal.string(from: NSNumber(value: value)) ?? String(value)
        }

        func energyString(_ value: Double) -> String {
            energy.string(from: NSNumber(value: value)) ?? String(value)
        }

        return DeviceDetailFormatters(
            percent: { "\(integerString($0))%" },
            celsius: { "\(oneDecimalString($0))°C" },
            kelvin: { "\(integerString($0)) K" },
            watts: { "\(oneDecimalString($0)) W" },
            kilowattHours: { "\(energyString($0)) kWh" },
            decibelMilliwatts: { "\(integerString($0)) dBm" },
            integer: { integerString($0) },
            compactMinutes: { "\(integerString($0)) min" },
            minuteCount: { minutes in
                let number = integerString(minutes)
                return minutes == 1 ? "\(number) minute" : "\(number) minutes"
            },
            degrees: { "\(integerString($0))°" },
            timeOfDay: { time.string(from: $0) }
        )
    }

    /// Production formatting entry point. Creation happens once, outside any
    /// view body, satisfying the A8 formatter-construction budget.
    static let `default` = DeviceDetailFormatters.make()

    /// Fixed-locale formatting used by tests and previews that need exact,
    /// reproducible copy independent of the host simulator locale.
    static let test = DeviceDetailFormatters.make(
        locale: Locale(identifier: "en_GB"),
        calendar: Calendar(identifier: .gregorian)
    )
}
