import Foundation
import HomeCore
@testable import HOMEos

/// Local deterministic schedule fixture. It is not Hive cloud data and never
/// depends on credentials or the network.
func makeHiveScheduleTestFixture(
    kind: HiveScheduleKind = .heating,
    timeZoneIdentifier: String = "Europe/London",
    weekdayBaseMinute: Int = 360,
    targetCelsius: Double = 20.0
) -> HiveWeeklySchedule {
    func heatingSlots(_ baseMinute: Int) -> [HiveScheduleSlot] {
        [
            HiveScheduleSlot(startMinute: baseMinute, value: .heating(targetCelsius: targetCelsius)),
            HiveScheduleSlot(startMinute: 1_080, value: .heating(targetCelsius: 16.0))
        ]
    }

    func hotWaterSlots(_ baseMinute: Int) -> [HiveScheduleSlot] {
        [
            HiveScheduleSlot(startMinute: baseMinute, value: .hotWater(isOn: true)),
            HiveScheduleSlot(startMinute: 1_080, value: .hotWater(isOn: false))
        ]
    }

    var days: [HiveScheduleDay: [HiveScheduleSlot]] = [:]
    for day in HiveScheduleDay.allCases {
        let weekendOffset: Int
        switch day {
        case .saturday, .sunday:
            weekendOffset = 60
        default:
            weekendOffset = 0
        }
        let minute = weekdayBaseMinute + weekendOffset
        days[day] = kind == .heating ? heatingSlots(minute) : hotWaterSlots(minute)
    }

    return try! HiveWeeklySchedule(
        kind: kind,
        timeZoneIdentifier: timeZoneIdentifier,
        days: days
    )
}

func makeHiveScheduleTestDevice(
    name: String = "Hall thermostat",
    kind: HiveScheduleKind = .heating
) -> Device {
    let capabilities: [Capability]
    let values: [StateKey: StateValue]
    switch kind {
    case .heating:
        capabilities = [.thermostat(ThermostatCapability(minimumCelsius: 5, maximumCelsius: 32))]
        values = [.thermostatMode: .string("schedule")]
    case .hotWater:
        capabilities = [.hotWater(HotWaterCapability())]
        values = [.hotWaterMode: .string("schedule")]
    }
    return makeDeviceDetailFixture(
        name: name,
        capabilities: capabilities,
        values: values,
        integrationID: "hive.main"
    )
}

actor FakeHiveScheduleBackend: HiveScheduleBackend {
    struct Replacement: Equatable, Sendable {
        var deviceID: DeviceID
        var schedule: HiveWeeklySchedule
    }

    enum Operation: Equatable, Sendable {
        case load(DeviceID, HiveScheduleKind)
        case replace(DeviceID, HiveWeeklySchedule)
    }

    private var schedules: [HiveScheduleKind: HiveWeeklySchedule]
    private var loadError: Error?
    private var replaceError: Error?
    private var refreshedDeviceOverride: Device?
    private var loadScheduleOverride: HiveWeeklySchedule?
    private var blockNextLoad = false
    private var blockedLoadContinuation: CheckedContinuation<Void, Never>?
    private(set) var operations: [Operation] = []
    private(set) var replacements: [Replacement] = []

    init(schedules: [HiveScheduleKind: HiveWeeklySchedule]) {
        self.schedules = schedules
    }

    func setRefreshedDevice(_ device: Device?) {
        refreshedDeviceOverride = device
    }

    func setLoadError(_ error: Error?) {
        loadError = error
    }

    func setReplaceError(_ error: Error?) {
        replaceError = error
    }

    func setLoadScheduleOverride(_ schedule: HiveWeeklySchedule?) {
        loadScheduleOverride = schedule
    }

    func setStoredSchedule(_ schedule: HiveWeeklySchedule) {
        schedules[schedule.kind] = schedule
    }

    func prepareToBlockNextLoad() {
        blockNextLoad = true
    }

    func isLoadBlocked() -> Bool {
        blockedLoadContinuation != nil
    }

    func releaseBlockedLoad() {
        blockedLoadContinuation?.resume()
        blockedLoadContinuation = nil
    }

    func storedSchedule(kind: HiveScheduleKind) -> HiveWeeklySchedule? {
        schedules[kind]
    }

    func loadSchedule(device: Device, kind: HiveScheduleKind) async throws -> HiveScheduleLoadResult {
        operations.append(.load(device.id, kind))
        // Capture the response before an artificial suspension so race tests can
        // distinguish an older slow completion from a newer reload.
        let scheduledResponse = loadScheduleOverride ?? schedules[kind]
        if blockNextLoad {
            blockNextLoad = false
            await withCheckedContinuation { continuation in
                blockedLoadContinuation = continuation
            }
        }
        if let loadError { throw loadError }
        guard let schedule = scheduledResponse else {
            throw HomeCoreError.unsupported("Fake Hive schedule is not present")
        }
        guard schedule.kind == kind else {
            throw HiveScheduleValidationError.wrongScheduleKind(expected: kind, actual: schedule.kind)
        }
        return HiveScheduleLoadResult(schedule: schedule, device: refreshedDeviceOverride ?? device)
    }

    func replaceSchedule(device: Device, with schedule: HiveWeeklySchedule) async throws -> Device {
        operations.append(.replace(device.id, schedule))
        if let replaceError { throw replaceError }
        let validated = try schedule.validated()
        schedules[validated.kind] = validated
        replacements.append(Replacement(deviceID: device.id, schedule: validated))
        return refreshedDeviceOverride ?? device
    }

    /// Guarded replacement mirrors the adapter: the write is rejected before
    /// anything is stored when the week Hive currently holds no longer matches
    /// the week the edit began from.
    func replaceSchedule(device: Device, with schedule: HiveWeeklySchedule, original: HiveWeeklySchedule) async throws -> Device {
        let current = schedules[original.kind] ?? original
        guard current == original else { throw HiveScheduleConflictError() }
        return try await replaceSchedule(device: device, with: schedule)
    }
}

struct HiveScheduleVerificationTestError: Error, CustomStringConvertible, Equatable, Sendable {
    var description: String {
        "Hive accepted the schedule write but verification did not match"
    }
}
