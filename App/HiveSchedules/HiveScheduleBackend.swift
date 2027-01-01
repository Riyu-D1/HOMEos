import Foundation
import HomeCore

/// Narrow adapter-specific schedule boundary. This protocol deliberately has
/// no authentication, persistence, credential or general device-command
/// surface; only the documented Hive weekly-schedule value API crosses it.
struct HiveScheduleLoadResult: Equatable, Sendable {
    var schedule: HiveWeeklySchedule
    /// Device state observed after the explicit load-time refresh. The editor
    /// uses it only for mode/range context; schedule truth remains the whole
    /// week value rather than being inferred from current state keys.
    var device: Device
}

protocol HiveScheduleBackend: Sendable {
    func loadSchedule(device: Device, kind: HiveScheduleKind) async throws -> HiveScheduleLoadResult
    /// Returns the device snapshot observed by exact post-write verification.
    /// Successful replacement must refresh mode/range context rather than
    /// presenting the pre-edit snapshot with a new verification timestamp.
    func replaceSchedule(device: Device, with schedule: HiveWeeklySchedule) async throws -> Device
    /// Guarded replacement that carries the normalized week the edit began
    /// from so the backend can reject the write if Hive changed meanwhile.
    func replaceSchedule(device: Device, with schedule: HiveWeeklySchedule, original: HiveWeeklySchedule) async throws -> Device
}

extension HiveScheduleBackend {
    func replaceSchedule(device: Device, with schedule: HiveWeeklySchedule, original: HiveWeeklySchedule) async throws -> Device {
        try await replaceSchedule(device: device, with: schedule)
    }
}

/// Production bridge that confines the frontend-contract-approved
/// `HiveSchedulingAdapter` cast to one small type. The adapter object itself
/// never reaches a view, editor reducer or shell presentation.
struct HomeControllerHiveScheduleBackend: HiveScheduleBackend {
    let controller: HomeController

    func loadSchedule(device: Device, kind: HiveScheduleKind) async throws -> HiveScheduleLoadResult {
        // Schedule replacement is destructive, so opening the editor performs
        // one explicit forced cloud refresh before reading the adapter-specific
        // value. This bypasses ordinary poll coalescing, is user-initiated
        // rather than continuous/background UI reloading, and a failure is
        // presented honestly instead of filling the week with stale or
        // invented slots.
        let hive = try await schedulingAdapter(device: device, kind: kind)
        let refreshedDevices = try await hive.refreshScheduleData()
        let schedule: HiveWeeklySchedule
        switch kind {
        case .heating:
            schedule = try await hive.heatingSchedule(deviceID: device.id)
        case .hotWater:
            schedule = try await hive.hotWaterSchedule(deviceID: device.id)
        }
        let refreshedDevice = refreshedDevices.first { $0.id == device.id } ?? device
        return HiveScheduleLoadResult(schedule: schedule, device: refreshedDevice)
    }

    func replaceSchedule(device: Device, with schedule: HiveWeeklySchedule) async throws -> Device {
        let hive = try await schedulingAdapter(device: device, kind: schedule.kind)
        switch schedule.kind {
        case .heating:
            return try await hive.replaceHeatingSchedule(deviceID: device.id, with: schedule)
        case .hotWater:
            return try await hive.replaceHotWaterSchedule(deviceID: device.id, with: schedule)
        }
    }

    func replaceSchedule(device: Device, with schedule: HiveWeeklySchedule, original: HiveWeeklySchedule) async throws -> Device {
        let hive = try await schedulingAdapter(device: device, kind: schedule.kind)
        switch schedule.kind {
        case .heating:
            return try await hive.replaceHeatingSchedule(deviceID: device.id, with: schedule, expectedOriginal: original)
        case .hotWater:
            return try await hive.replaceHotWaterSchedule(deviceID: device.id, with: schedule, expectedOriginal: original)
        }
    }

    private func schedulingAdapter(device: Device, kind: HiveScheduleKind) async throws -> any HiveSchedulingAdapter {
        guard let adapter = await controller.adapter(id: device.integrationID) else {
            throw HomeCoreError.notConfigured("No adapter registered for \(device.integrationID.rawValue)")
        }
        guard let hive = adapter as? any HiveSchedulingAdapter else {
            throw HomeCoreError.unsupported("Integration \(device.integrationID.rawValue) does not support Hive \(kind.rawValue) schedules")
        }
        return hive
    }
}
