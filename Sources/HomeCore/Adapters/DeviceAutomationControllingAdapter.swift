import Foundation

/// Adapter surface for device-local automation rules (schedules, countdown
/// timers and away mode). These operations are richer than the single-value
/// `DeviceCommand` path and are therefore exposed as typed helper methods,
/// mirroring the Hive schedule and Ring media helper boundaries. Implementations
/// must still enforce per-device capability support and validation.
public protocol DeviceAutomationControllingAdapter: IntegrationAdapter {
    func automationSnapshot(deviceID: DeviceID) async throws -> DeviceAutomationSnapshot

    func addScheduleRule(_ rule: DeviceScheduleRule, deviceID: DeviceID) async throws -> DeviceScheduleRule
    func editScheduleRule(_ rule: DeviceScheduleRule, deviceID: DeviceID) async throws
    func removeScheduleRules(ids: [String], deviceID: DeviceID) async throws
    func removeAllScheduleRules(deviceID: DeviceID) async throws
    func setScheduleEnabled(_ enabled: Bool, deviceID: DeviceID) async throws

    func addCountdownTimer(delaySeconds: Int, desiredStates: [String: JSONValue], deviceID: DeviceID) async throws -> DeviceCountdownRule
    func editCountdownTimer(_ rule: DeviceCountdownRule, deviceID: DeviceID) async throws
    func removeCountdownTimers(ids: [String], deviceID: DeviceID) async throws
    func removeAllCountdownTimers(deviceID: DeviceID) async throws
    func replaceCountdownTimer(delaySeconds: Int, desiredStates: [String: JSONValue], deviceID: DeviceID) async throws -> DeviceCountdownRule

    func addAwayModeRule(_ rule: DeviceAwayModeRule, deviceID: DeviceID) async throws -> DeviceAwayModeRule
    func editAwayModeRule(_ rule: DeviceAwayModeRule, deviceID: DeviceID) async throws
    func removeAwayModeRules(ids: [String], deviceID: DeviceID) async throws
    func removeAllAwayModeRules(deviceID: DeviceID) async throws
    func setAwayModeEnabled(_ enabled: Bool, deviceID: DeviceID) async throws
}
