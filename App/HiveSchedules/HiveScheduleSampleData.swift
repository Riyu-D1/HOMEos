import Foundation
import HomeCore

/// Deterministic read-only Hive schedule fixture used only by `--sample-ui`.
/// It is app-owned sample presentation data, not a fake writeable backend and
/// not live Hive evidence.
enum HiveScheduleSampleData {
    static let heatingSchedule: HiveWeeklySchedule = makeHeatingSchedule()
    static let hotWaterSchedule: HiveWeeklySchedule = makeHotWaterSchedule()

    private static func heatingSlot(_ minute: Int, _ target: Double) -> HiveScheduleSlot {
        HiveScheduleSlot(startMinute: minute, value: .heating(targetCelsius: target))
    }

    private static func hotWaterSlot(_ minute: Int, _ isOn: Bool) -> HiveScheduleSlot {
        HiveScheduleSlot(startMinute: minute, value: .hotWater(isOn: isOn))
    }

    private static func makeHeatingSchedule() -> HiveWeeklySchedule {
        let weekdays: [HiveScheduleSlot] = [
            heatingSlot(300, 19.0),   // 05:00
            heatingSlot(420, 21.0),   // 07:00
            heatingSlot(540, 16.5),   // 09:00
            heatingSlot(1_020, 20.5), // 17:00
            heatingSlot(1_320, 16.0)  // 22:00
        ]
        let weekend: [HiveScheduleSlot] = [
            heatingSlot(420, 19.5),
            heatingSlot(600, 21.0),
            heatingSlot(1_320, 16.0)
        ]
        do {
            return try HiveWeeklySchedule(
                kind: .heating,
                timeZoneIdentifier: "Europe/London",
                days: [
                    .monday: weekdays,
                    .tuesday: weekdays,
                    .wednesday: weekdays,
                    .thursday: weekdays,
                    .friday: weekdays,
                    .saturday: weekend,
                    .sunday: weekend
                ]
            )
        } catch {
            preconditionFailure("The static sample Hive schedule must satisfy backend validation")
        }
    }

    private static func makeHotWaterSchedule() -> HiveWeeklySchedule {
        let weekday: [HiveScheduleSlot] = [
            hotWaterSlot(330, true),   // 05:30
            hotWaterSlot(510, false),  // 08:30
            hotWaterSlot(1_020, true), // 17:00
            hotWaterSlot(1_260, false) // 21:00
        ]
        let weekend: [HiveScheduleSlot] = [
            hotWaterSlot(420, true),
            hotWaterSlot(600, false),
            hotWaterSlot(1_080, true),
            hotWaterSlot(1_320, false)
        ]
        do {
            return try HiveWeeklySchedule(
                kind: .hotWater,
                timeZoneIdentifier: "Europe/London",
                days: [
                    .monday: weekday,
                    .tuesday: weekday,
                    .wednesday: weekday,
                    .thursday: weekday,
                    .friday: weekday,
                    .saturday: weekend,
                    .sunday: weekend
                ]
            )
        } catch {
            preconditionFailure("The static sample Hive hot-water schedule must satisfy backend validation")
        }
    }
}

/// Read-only sample backend. Replacement always throws, although the editor
/// also disables every edit/save path in sample mode so this error is not
/// presented as though a real Hive write had been attempted.
struct SampleHiveScheduleBackend: HiveScheduleBackend {
    func loadSchedule(device: Device, kind: HiveScheduleKind) async throws -> HiveScheduleLoadResult {
        switch kind {
        case .heating:
            return HiveScheduleLoadResult(schedule: HiveScheduleSampleData.heatingSchedule, device: device)
        case .hotWater:
            return HiveScheduleLoadResult(schedule: HiveScheduleSampleData.hotWaterSchedule, device: device)
        }
    }

    func replaceSchedule(device: Device, with schedule: HiveWeeklySchedule) async throws -> Device {
        throw HomeCoreError.unsupported("Sample Hive schedule data is read-only")
    }
}
