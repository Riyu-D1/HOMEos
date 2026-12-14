import Foundation
import HomeCore

enum FakeExecutionBehavior: Sendable {
    case complete
    case accept
    case completeWithoutStateUpdate
    case completeWithoutVerification
    case reject
    case fail
    case hold
}

/// Small test adapter owned by this target. It intentionally implements only the
/// public IntegrationAdapter contract rather than depending on HomeCoreTests internals.
actor FakeIntegrationAdapter: IntegrationAdapter {
    let integrationID: IntegrationID
    let kind: IntegrationKind = .tapo

    private let events = AdapterEventBroadcaster()
    private let health = AdapterHealthBroadcaster(initial: AdapterHealth(state: .ready))
    private var devices: [Device]
    private var started = false
    private var behavior: FakeExecutionBehavior = .complete
    private var executionCount = 0
    private var refreshCount = 0
    private var executedCommands: [DeviceCommand] = []
    private var holdReleaseRequested = false
    private var heldExecutionContinuation: CheckedContinuation<Void, Never>?

    init(devices: [Device], integrationID: IntegrationID = "fake") {
        self.devices = devices
        self.integrationID = integrationID
    }

    var isStarted: Bool { started }
    var healthSnapshot: AdapterHealth { health.health() }

    func start() async throws {
        started = true
    }

    func stop() async {
        started = false
    }

    func discoverDevices() async throws -> [Device] {
        devices
    }

    func refreshAll() async throws {
        refreshCount += 1
        events.publish(.devicesChanged(devices))
    }

    func refresh(deviceID: DeviceID) async throws {
        if let device = devices.first(where: { $0.id == deviceID }) {
            events.publish(.deviceStateChanged(device))
        }
    }

    func execute(_ command: DeviceCommand, on deviceID: DeviceID) async throws -> CommandResult {
        executionCount += 1
        executedCommands.append(command)

        if behavior == .hold, !holdReleaseRequested {
            await withCheckedContinuation { continuation in
                heldExecutionContinuation = continuation
            }
        }

        switch behavior {
        case .fail:
            throw HomeCoreError.network("fake adapter failure")
        case .reject:
            return CommandResult(deviceID: deviceID, command: command, status: .rejected, message: "Rejected by fake adapter")
        case .complete, .hold:
            applyStateUpdate(for: command, on: deviceID)
            return CommandResult(deviceID: deviceID, command: command, status: .completed, refreshPerformed: true)
        case .accept:
            return CommandResult(deviceID: deviceID, command: command, status: .accepted, refreshPerformed: false)
        case .completeWithoutStateUpdate:
            return CommandResult(deviceID: deviceID, command: command, status: .completed, refreshPerformed: true)
        case .completeWithoutVerification:
            return CommandResult(deviceID: deviceID, command: command, status: .completed, refreshPerformed: false)
        }
    }

    nonisolated func eventStream() -> AsyncStream<AdapterEvent> {
        events.stream()
    }

    nonisolated func healthStream() -> AsyncStream<AdapterHealth> {
        health.stream()
    }

    func setBehavior(_ newBehavior: FakeExecutionBehavior) {
        behavior = newBehavior
    }

    /// Rearms the held-execution behavior after a previous held call has completed.
    /// Tests use this when they need two distinct pending windows on one fake adapter.
    func holdNextExecution() {
        behavior = .hold
        holdReleaseRequested = false
    }

    func releaseHeldExecution() {
        holdReleaseRequested = true
        heldExecutionContinuation?.resume()
        heldExecutionContinuation = nil
    }

    func executionCallCount() -> Int {
        executionCount
    }

    func refreshCallCount() -> Int {
        refreshCount
    }

    func commands() -> [DeviceCommand] {
        executedCommands
    }

    func publishPower(_ value: Bool, deviceID: DeviceID? = nil) {
        guard let index = indexForUpdate(deviceID: deviceID) else { return }
        devices[index].state[.power] = .bool(value)
        devices[index].state.updatedAt = Date()
        events.publish(.deviceStateChanged(devices[index]))
    }

    func removeDevice(deviceID: DeviceID? = nil) {
        guard let index = indexForUpdate(deviceID: deviceID) else { return }
        devices.remove(at: index)
    }

    func publishHealth(_ adapterHealth: AdapterHealth) {
        health.publish(adapterHealth)
    }

    private func indexForUpdate(deviceID: DeviceID?) -> Int? {
        if let deviceID {
            return devices.firstIndex(where: { $0.id == deviceID })
        }
        return devices.indices.first
    }

    private func applyStateUpdate(for command: DeviceCommand, on deviceID: DeviceID) {
        guard let index = devices.firstIndex(where: { $0.id == deviceID }) else { return }
        var device = devices[index]
        switch command {
        case .setPower(let value):
            device.state[.power] = .bool(value)
        case .setBrightness(let percent):
            device.state[.brightnessPercent] = .int(percent)
        case .setThermostatSetpoint(let celsius):
            device.state[.targetTemperatureCelsius] = .double(celsius)
        case .setThermostatMode(let mode):
            device.state[.thermostatMode] = .string(mode.rawValue)
        case .setHeatOnDemand(let enabled):
            device.state[.heatOnDemandEnabled] = .bool(enabled)
        case .setCameraLight(let value):
            device.state[.cameraLightOn] = .bool(value)
        case .setSiren(let active):
            device.state[.sirenActive] = .bool(active)
        default:
            return
        }
        device.state.updatedAt = Date()
        device.state.isReachable = true
        device.state.isStale = false
        if device.connectivity == .unknown {
            device.connectivity = .online
        }
        devices[index] = device
        events.publish(.deviceStateChanged(device))
    }
}
