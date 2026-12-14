import Foundation
import HomeCore
import Testing
@testable import HomeAppCore

private struct ScriptedHomeStoreAIProvider: AICommandProvider {
    let handler: @Sendable (String, AIHomeSnapshot) async throws -> AIProviderProposal

    func proposeCommands(prompt: String, snapshot: AIHomeSnapshot) async throws -> AIProviderProposal {
        try await handler(prompt, snapshot)
    }
}

@MainActor
struct HomeStoreCommandTests {
    @Test func pendingPowerLifecycleIsOptimisticSeparateAndClearsOnAuthoritativeConfirmation() async throws {
        let device = makePowerDevice(nativeID: "power-success", power: false)
        let environment = try await makeSeededController(devices: [device])
        let testDefaults = makeTestUserDefaults()
        defer { cleanupTestUserDefaults(testDefaults.defaults, suiteName: testDefaults.suiteName) }
        let store = HomeStore(
            controller: environment.controller,
            favouritesPersistence: UserDefaultsDeviceFavouritesStore(userDefaults: testDefaults.defaults),
            pendingTimeout: 1,
            invalidationCoalescingInterval: 0.03
        )
        defer { store.stop() }
        await store.start()

        let outcome = store.submitCommand(.setPower(true), on: device.id)
        guard case .started(let pending) = outcome else {
            Issue.record("Expected power command to start, got \(outcome)")
            return
        }
        let key = pending.key

        #expect(store.pendingCommands[key]?.requestedPowerState == true)
        #expect(store.devices.first?.state[.power]?.boolValue == false)
        #expect(store.powerPresentation(for: device.id)?.status == .pending)
        #expect(store.powerPresentation(for: device.id)?.visualEmphasis == .pendingOn)
        #expect(store.powerPresentation(for: device.id)?.isConfirmedCurrentlyOn == false)

        let duplicate = store.submitCommand(.setPower(false), on: device.id)
        guard case .duplicate(let existing) = duplicate else {
            Issue.record("Expected duplicate submission prevention, got \(duplicate)")
            return
        }
        #expect(existing.id == pending.id)

        let confirmed = await waitUntil(timeout: 1.0) {
            store.pendingCommands.isEmpty && store.devices.first?.state[.power]?.boolValue == true
        }
        #expect(confirmed)
        #expect(store.commandErrors.isEmpty)
        #expect(await environment.adapter.executionCallCount() == 1)
        #expect(store.powerPresentation(for: device.id)?.status == .on)
        #expect(store.powerPresentation(for: device.id)?.visualEmphasis == .active)

        let completionActivity = await waitUntil(timeout: 1.0) {
            store.recentActivity.contains { $0.kind == .commandCompleted }
        }
        #expect(completionActivity)
    }

    @Test func sensitiveCommandRequiresExplicitApprovalBeforeBackendExecution() async throws {
        let device = makeThermostatDevice(nativeID: "sensitive-thermostat", targetCelsius: 19)
        let environment = try await makeSeededController(devices: [device])
        let testDefaults = makeTestUserDefaults()
        defer { cleanupTestUserDefaults(testDefaults.defaults, suiteName: testDefaults.suiteName) }
        let store = HomeStore(
            controller: environment.controller,
            favouritesPersistence: UserDefaultsDeviceFavouritesStore(userDefaults: testDefaults.defaults),
            pendingTimeout: 1,
            invalidationCoalescingInterval: 0.03
        )
        defer { store.stop() }
        await store.start()

        let outcome = store.submitCommand(.setThermostatSetpoint(celsius: 22), on: device.id)
        guard case .confirmationRequired(let request) = outcome else {
            Issue.record("Expected sensitive confirmation outcome, got \(outcome)")
            return
        }
        #expect(store.sensitiveCommandRequests[request.id]?.command == .setThermostatSetpoint(celsius: 22))
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(await environment.adapter.executionCallCount() == 0)
        #expect(store.pendingCommands.isEmpty)

        guard let approvalOutcome = store.approveSensitiveCommand(id: request.id) else {
            Issue.record("Expected stored sensitive request to approve")
            return
        }
        guard case .started = approvalOutcome else {
            Issue.record("Expected approved sensitive command to start, got \(approvalOutcome)")
            return
        }
        #expect(store.sensitiveCommandRequests.isEmpty)

        let confirmed = await waitUntil(timeout: 1.0) {
            store.pendingCommands.isEmpty
                && store.devices.first?.state[.targetTemperatureCelsius]?.doubleValue == 22
        }
        #expect(confirmed)
        #expect(await environment.adapter.executionCallCount() == 1)
        #expect(await environment.adapter.commands() == [.setThermostatSetpoint(celsius: 22)])
    }

    @Test func validationFailureDoesNotReachBackendAndPublishesActionableError() async throws {
        let device = makePowerDevice(
            nativeID: "invalid-brightness",
            power: false,
            additionalCapabilities: [.brightness(BrightnessCapability())]
        )
        let environment = try await makeSeededController(devices: [device])
        let testDefaults = makeTestUserDefaults()
        defer { cleanupTestUserDefaults(testDefaults.defaults, suiteName: testDefaults.suiteName) }
        let store = HomeStore(
            controller: environment.controller,
            favouritesPersistence: UserDefaultsDeviceFavouritesStore(userDefaults: testDefaults.defaults),
            invalidationCoalescingInterval: 0.03
        )
        defer { store.stop() }
        await store.start()

        let outcome = store.submitCommand(.setBrightness(percent: 150), on: device.id)
        guard case .invalid(let error) = outcome else {
            Issue.record("Expected validation failure, got \(outcome)")
            return
        }
        let key = PendingCommandKey(deviceID: device.id, control: .brightness)
        #expect(error.kind == .invalidValue)
        #expect(error.action == .adjustCommand)
        #expect(store.commandErrors[key]?.kind == .invalidValue)
        #expect(store.pendingCommands.isEmpty)

        let unsupportedOutcome = store.submitCommand(.setColorHSV(hue: 20, saturation: 50, brightness: nil), on: device.id)
        guard case .invalid(let unsupportedError) = unsupportedOutcome else {
            Issue.record("Expected unsupported-capability validation failure, got \(unsupportedOutcome)")
            return
        }
        #expect(unsupportedError.kind == .unsupportedCapability)
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(await environment.adapter.executionCallCount() == 0)
    }

    @Test func adapterFailureClearsPendingAndLeavesLastConfirmedState() async throws {
        let device = makePowerDevice(nativeID: "power-failure", power: false)
        let environment = try await makeSeededController(devices: [device])
        await environment.adapter.setBehavior(.fail)
        let testDefaults = makeTestUserDefaults()
        defer { cleanupTestUserDefaults(testDefaults.defaults, suiteName: testDefaults.suiteName) }
        let store = HomeStore(
            controller: environment.controller,
            favouritesPersistence: UserDefaultsDeviceFavouritesStore(userDefaults: testDefaults.defaults),
            pendingTimeout: 1,
            invalidationCoalescingInterval: 0.03
        )
        defer { store.stop() }
        await store.start()

        guard case .started(let pending) = store.submitCommand(.setPower(true), on: device.id) else {
            Issue.record("Expected power command to start")
            return
        }

        let failed = await waitUntil(timeout: 1.0) {
            store.commandErrors[pending.key]?.kind == .failed
        }
        #expect(failed)
        #expect(store.pendingCommands.isEmpty)
        #expect(store.devices.first?.state[.power]?.boolValue == false)
        #expect(store.powerPresentation(for: device.id)?.status == .off)
        #expect(store.powerPresentation(for: device.id)?.visualEmphasis == .neutral)
    }

    @Test func adapterRejectionClearsPendingWithRejectionError() async throws {
        let device = makePowerDevice(nativeID: "power-rejection", power: false)
        let environment = try await makeSeededController(devices: [device])
        await environment.adapter.setBehavior(.reject)
        let testDefaults = makeTestUserDefaults()
        defer { cleanupTestUserDefaults(testDefaults.defaults, suiteName: testDefaults.suiteName) }
        let store = HomeStore(
            controller: environment.controller,
            favouritesPersistence: UserDefaultsDeviceFavouritesStore(userDefaults: testDefaults.defaults),
            pendingTimeout: 1,
            invalidationCoalescingInterval: 0.03
        )
        defer { store.stop() }
        await store.start()

        guard case .started(let pending) = store.submitCommand(.setPower(true), on: device.id) else {
            Issue.record("Expected power command to start")
            return
        }

        let rejected = await waitUntil(timeout: 1.0) {
            store.commandErrors[pending.key]?.kind == .rejected
        }
        #expect(rejected)
        #expect(store.commandErrors[pending.key]?.action == .checkDeviceOrIntegration)
        #expect(store.pendingCommands.isEmpty)
        #expect(store.devices.first?.state[.power]?.boolValue == false)
    }

    @Test func completedCommandWithoutAuthoritativeStateConfirmationTimesOut() async throws {
        let device = makePowerDevice(nativeID: "power-no-state-confirmation", power: false)
        let environment = try await makeSeededController(devices: [device])
        await environment.adapter.setBehavior(.completeWithoutVerification)
        let testDefaults = makeTestUserDefaults()
        defer { cleanupTestUserDefaults(testDefaults.defaults, suiteName: testDefaults.suiteName) }
        let store = HomeStore(
            controller: environment.controller,
            favouritesPersistence: UserDefaultsDeviceFavouritesStore(userDefaults: testDefaults.defaults),
            pendingTimeout: 0.2,
            invalidationCoalescingInterval: 0.03
        )
        defer { store.stop() }
        await store.start()

        guard case .started(let pending) = store.submitCommand(.setPower(true), on: device.id) else {
            Issue.record("Expected power command to start")
            return
        }

        let timedOut = await waitUntil(timeout: 1.0) {
            store.commandErrors[pending.key]?.kind == .timedOut
        }
        #expect(timedOut)
        #expect(await environment.adapter.executionCallCount() == 1)
        #expect(store.pendingCommands.isEmpty)
        #expect(store.devices.first?.state[.power]?.boolValue == false)
    }

    @Test func preCommandMatchingStateDoesNotConfirmWhileExecutionIsHeld() async throws {
        let device = makePowerDevice(nativeID: "power-already-on-held", power: true)
        let environment = try await makeSeededController(devices: [device])
        await environment.adapter.setBehavior(.hold)
        let testDefaults = makeTestUserDefaults()
        defer { cleanupTestUserDefaults(testDefaults.defaults, suiteName: testDefaults.suiteName) }
        let store = HomeStore(
            controller: environment.controller,
            favouritesPersistence: UserDefaultsDeviceFavouritesStore(userDefaults: testDefaults.defaults),
            pendingTimeout: 1,
            invalidationCoalescingInterval: 0.03
        )
        defer { store.stop() }
        await store.start()

        guard case .started(let pending) = store.submitCommand(.setPower(true), on: device.id) else {
            Issue.record("Expected power command to start")
            return
        }

        let executionStarted = await waitUntil(timeout: 1.0) {
            await environment.adapter.executionCallCount() == 1
        }
        #expect(executionStarted)

        // Allow the command-accepted/loading invalidations to complete their
        // coalesced authoritative refresh. The pre-command `power == true`
        // snapshot must not clear the overlay while adapter execution is held.
        try await Task.sleep(nanoseconds: 120_000_000)
        #expect(store.pendingCommands[pending.key]?.id == pending.id)

        await environment.adapter.releaseHeldExecution()
        let confirmed = await waitUntil(timeout: 1.0) {
            store.pendingCommands.isEmpty
        }
        #expect(confirmed)
        #expect(store.commandErrors.isEmpty)
    }

    @Test func completedNoOpWithoutFreshAuthoritativeStateDoesNotConfirmFromPreCommandSnapshot() async throws {
        let device = makePowerDevice(nativeID: "power-noop-stale-confirmation", power: true)
        let environment = try await makeSeededController(devices: [device])
        await environment.adapter.setBehavior(.completeWithoutVerification)
        let testDefaults = makeTestUserDefaults()
        defer { cleanupTestUserDefaults(testDefaults.defaults, suiteName: testDefaults.suiteName) }
        let store = HomeStore(
            controller: environment.controller,
            favouritesPersistence: UserDefaultsDeviceFavouritesStore(userDefaults: testDefaults.defaults),
            pendingTimeout: 0.2,
            invalidationCoalescingInterval: 0.03
        )
        defer { store.stop() }
        await store.start()

        guard case .started(let pending) = store.submitCommand(.setPower(true), on: device.id) else {
            Issue.record("Expected power command to start")
            return
        }

        let timedOut = await waitUntil(timeout: 1.0) {
            store.commandErrors[pending.key]?.kind == .timedOut
        }
        #expect(timedOut)
        #expect(await environment.adapter.executionCallCount() == 1)
        #expect(store.pendingCommands.isEmpty)
    }

    @Test func completedVerifiedNoOpConfirmsEvenWhenStateTimestampIsPreserved() async throws {
        let device = makePowerDevice(nativeID: "power-verified-noop", power: true)
        let environment = try await makeSeededController(devices: [device])
        // This behavior models Hive/Ring's verified no-op path: the adapter
        // re-read backend state but preserves `updatedAt` because the semantic
        // device state did not change.
        await environment.adapter.setBehavior(.completeWithoutStateUpdate)
        let testDefaults = makeTestUserDefaults()
        defer { cleanupTestUserDefaults(testDefaults.defaults, suiteName: testDefaults.suiteName) }
        let store = HomeStore(
            controller: environment.controller,
            favouritesPersistence: UserDefaultsDeviceFavouritesStore(userDefaults: testDefaults.defaults),
            pendingTimeout: 1,
            invalidationCoalescingInterval: 0.03
        )
        defer { store.stop() }
        await store.start()

        guard case .started(_) = store.submitCommand(.setPower(true), on: device.id) else {
            Issue.record("Expected power command to start")
            return
        }

        let confirmed = await waitUntil(timeout: 0.8) {
            store.pendingCommands.isEmpty
        }
        #expect(confirmed)
        #expect(store.commandErrors.isEmpty)
        #expect(await environment.adapter.executionCallCount() == 1)
    }

    @Test func pendingTimeoutRollsBackAndLateCompletionDoesNotResurrectPendingState() async throws {
        let device = makePowerDevice(nativeID: "power-timeout", power: false)
        let environment = try await makeSeededController(devices: [device])
        await environment.adapter.setBehavior(.hold)
        let testDefaults = makeTestUserDefaults()
        defer { cleanupTestUserDefaults(testDefaults.defaults, suiteName: testDefaults.suiteName) }
        let store = HomeStore(
            controller: environment.controller,
            favouritesPersistence: UserDefaultsDeviceFavouritesStore(userDefaults: testDefaults.defaults),
            pendingTimeout: 0.2,
            invalidationCoalescingInterval: 0.03
        )
        defer { store.stop() }
        await store.start()

        guard case .started(let pending) = store.submitCommand(.setPower(true), on: device.id) else {
            Issue.record("Expected power command to start")
            return
        }

        let backendExecutionVisible = await waitUntil(timeout: 1.0) {
            store.loadingState.executingDeviceIDs.contains(device.id)
        }
        #expect(backendExecutionVisible)

        let timedOut = await waitUntil(timeout: 1.0) {
            store.commandErrors[pending.key]?.kind == .timedOut
        }
        #expect(timedOut)
        #expect(store.commandErrors[pending.key]?.action == .verifyDeviceState)
        #expect(store.pendingCommands.isEmpty)
        #expect(store.devices.first?.state[.power]?.boolValue == false)

        await environment.adapter.releaseHeldExecution()
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(store.pendingCommands.isEmpty)
        #expect(store.commandErrors[pending.key]?.kind == .timedOut)
    }

    @Test func externallyApprovedSensitiveCommandUsesPendingPipelineWithoutSecondConfirmationRequest() async throws {
        let device = makeThermostatDevice(nativeID: "external-sensitive-thermostat", targetCelsius: 19)
        let environment = try await makeSeededController(devices: [device])
        await environment.adapter.setBehavior(.hold)
        let testDefaults = makeTestUserDefaults()
        defer { cleanupTestUserDefaults(testDefaults.defaults, suiteName: testDefaults.suiteName) }
        let store = HomeStore(
            controller: environment.controller,
            favouritesPersistence: UserDefaultsDeviceFavouritesStore(userDefaults: testDefaults.defaults),
            pendingTimeout: 5,
            invalidationCoalescingInterval: 0.03
        )
        defer { store.stop() }
        await store.start()

        let command = DeviceCommand.setThermostatSetpoint(celsius: 22)
        let key = PendingCommandKey(deviceID: device.id, control: .thermostat)
        let executor = store.makeExternallyApprovedCommandExecutor()
        let executionTask = Task {
            try await executor(command, device.id)
        }

        let executionStarted = await waitUntil(timeout: 1.0) {
            await environment.adapter.executionCallCount() == 1
        }
        #expect(executionStarted)
        #expect(store.sensitiveCommandRequests.isEmpty)
        #expect(store.pendingCommands[key]?.command == command)
        #expect(store.commandErrors.isEmpty)

        await environment.adapter.releaseHeldExecution()
        let result = try await executionTask.value
        #expect(result.command == command)
        #expect(result.deviceID == device.id)
        #expect(result.status == .completed)
        #expect(result.refreshPerformed)

        let confirmed = await waitUntil(timeout: 1.0) {
            store.pendingCommands.isEmpty
                && store.devices.first?.state[.targetTemperatureCelsius]?.doubleValue == 22
        }
        #expect(confirmed)
        #expect(store.sensitiveCommandRequests.isEmpty)
        #expect(store.commandErrors.isEmpty)
        #expect(await environment.adapter.executionCallCount() == 1)
        #expect(await environment.adapter.commands() == [command])
    }

    @Test func aiAssistantApprovalCanExecuteThroughStorePipelineWithoutAdditionalStoreConfirmation() async throws {
        let device = makeThermostatDevice(nativeID: "ai-store-thermostat", targetCelsius: 19)
        let environment = try await makeSeededController(devices: [device])
        let testDefaults = makeTestUserDefaults()
        defer { cleanupTestUserDefaults(testDefaults.defaults, suiteName: testDefaults.suiteName) }
        let store = HomeStore(
            controller: environment.controller,
            favouritesPersistence: UserDefaultsDeviceFavouritesStore(userDefaults: testDefaults.defaults),
            pendingTimeout: 5,
            invalidationCoalescingInterval: 0.03
        )
        defer { store.stop() }
        await store.start()

        let service = AIAssistantService(
            controller: environment.controller,
            persistence: environment.persistence,
            provider: ScriptedHomeStoreAIProvider { _, snapshot in
                let reference = try #require(snapshot.devices.first?.reference)
                return AIProviderProposal(summary: "Set the thermostat to 21°C", commands: [
                    AIProviderCommand(device: reference, command: .object([
                        "type": .string("setThermostatSetpoint"),
                        "celsius": .number(21)
                    ]))
                ])
            },
            commandExecutor: store.makeExternallyApprovedCommandExecutor()
        )

        let outcome = try await service.propose(prompt: "warm the room")
        guard case .confirmationRequired(let confirmation) = outcome else {
            Issue.record("Expected sensitive AI confirmation, got \(outcome)")
            return
        }
        #expect(await environment.adapter.executionCallCount() == 0)
        #expect(store.sensitiveCommandRequests.isEmpty)
        #expect(store.pendingCommands.isEmpty)

        let results = try await service.approve(id: confirmation.id)
        #expect(results.count == 1)
        #expect(results.first?.status == .completed)
        #expect(results.first?.command == .setThermostatSetpoint(celsius: 21))

        let confirmed = await waitUntil(timeout: 1.0) {
            store.pendingCommands.isEmpty
                && store.devices.first?.state[.targetTemperatureCelsius]?.doubleValue == 21
        }
        #expect(confirmed)
        #expect(store.sensitiveCommandRequests.isEmpty)
        #expect(store.commandErrors.isEmpty)
        #expect(await environment.adapter.executionCallCount() == 1)
        #expect(await environment.adapter.commands() == [.setThermostatSetpoint(celsius: 21)])
    }

    @Test func manualAndExternallyApprovedCommandsShareDuplicatePrevention() async throws {
        let device = makePowerDevice(nativeID: "shared-duplicate-power", power: false)
        let environment = try await makeSeededController(devices: [device])
        await environment.adapter.setBehavior(.hold)
        let testDefaults = makeTestUserDefaults()
        defer { cleanupTestUserDefaults(testDefaults.defaults, suiteName: testDefaults.suiteName) }
        let store = HomeStore(
            controller: environment.controller,
            favouritesPersistence: UserDefaultsDeviceFavouritesStore(userDefaults: testDefaults.defaults),
            pendingTimeout: 5,
            invalidationCoalescingInterval: 0.03
        )
        defer { store.stop() }
        await store.start()

        guard case .started = store.submitCommand(.setPower(true), on: device.id) else {
            Issue.record("Expected manual power command to start")
            return
        }
        let manualExecutionStarted = await waitUntil(timeout: 1.0) {
            await environment.adapter.executionCallCount() == 1
        }
        #expect(manualExecutionStarted)

        do {
            _ = try await store.executeExternallyApprovedCommand(.setPower(false), on: device.id)
            Issue.record("Expected externally approved duplicate to be rejected before execution")
        } catch {
            #expect(String(describing: error).contains("already pending"))
        }
        #expect(await environment.adapter.executionCallCount() == 1)
        #expect(store.pendingCommands.count == 1)

        await environment.adapter.releaseHeldExecution()
        let manualConfirmed = await waitUntil(timeout: 1.0) {
            store.pendingCommands.isEmpty
        }
        #expect(manualConfirmed)

        await environment.adapter.holdNextExecution()
        let externallyApprovedTask = Task {
            try await store.executeExternallyApprovedCommand(.setPower(false), on: device.id)
        }
        let externalExecutionStarted = await waitUntil(timeout: 1.0) {
            await environment.adapter.executionCallCount() == 2
        }
        #expect(externalExecutionStarted)

        let duplicateOutcome = store.submitCommand(.setPower(true), on: device.id)
        guard case .duplicate(let existing) = duplicateOutcome else {
            Issue.record("Expected manual duplicate submission prevention, got \(duplicateOutcome)")
            return
        }
        #expect(existing.command == .setPower(false))
        #expect(await environment.adapter.executionCallCount() == 2)

        await environment.adapter.releaseHeldExecution()
        let result = try await externallyApprovedTask.value
        #expect(result.status == .completed)
        let externalConfirmed = await waitUntil(timeout: 1.0) {
            store.pendingCommands.isEmpty
        }
        #expect(externalConfirmed)
        #expect(await environment.adapter.executionCallCount() == 2)
    }

    @Test func externallyApprovedRejectionReturnsBackendResultAndPopulatesPipelineError() async throws {
        let device = makePowerDevice(nativeID: "external-rejection-power", power: false)
        let environment = try await makeSeededController(devices: [device])
        await environment.adapter.setBehavior(.reject)
        let testDefaults = makeTestUserDefaults()
        defer { cleanupTestUserDefaults(testDefaults.defaults, suiteName: testDefaults.suiteName) }
        let store = HomeStore(
            controller: environment.controller,
            favouritesPersistence: UserDefaultsDeviceFavouritesStore(userDefaults: testDefaults.defaults),
            pendingTimeout: 1,
            invalidationCoalescingInterval: 0.03
        )
        defer { store.stop() }
        await store.start()

        let command = DeviceCommand.setPower(true)
        let result = try await store.executeExternallyApprovedCommand(command, on: device.id)
        let key = PendingCommandKey(deviceID: device.id, control: .power)

        #expect(result.deviceID == device.id)
        #expect(result.command == command)
        #expect(result.status == .rejected)
        #expect(result.message == "Rejected by fake adapter")
        #expect(store.pendingCommands.isEmpty)
        #expect(store.commandErrors[key]?.kind == .rejected)
        #expect(store.commandErrors[key]?.action == .checkDeviceOrIntegration)
        #expect(store.devices.first?.state[.power]?.boolValue == false)
        #expect(await environment.adapter.executionCallCount() == 1)
    }

    @Test func externallyApprovedAcceptedResultReturnsWhilePendingAndThenUsesNormalTimeout() async throws {
        let device = makePowerDevice(nativeID: "external-accepted-power", power: false)
        let environment = try await makeSeededController(devices: [device])
        await environment.adapter.setBehavior(.accept)
        let testDefaults = makeTestUserDefaults()
        defer { cleanupTestUserDefaults(testDefaults.defaults, suiteName: testDefaults.suiteName) }
        let store = HomeStore(
            controller: environment.controller,
            favouritesPersistence: UserDefaultsDeviceFavouritesStore(userDefaults: testDefaults.defaults),
            pendingTimeout: 1.0,
            invalidationCoalescingInterval: 0.03
        )
        defer { store.stop() }
        await store.start()

        let command = DeviceCommand.setPower(true)
        let key = PendingCommandKey(deviceID: device.id, control: .power)
        let result = try await store.executeExternallyApprovedCommand(command, on: device.id)

        #expect(result.status == .accepted)
        #expect(result.command == command)
        #expect(store.pendingCommands[key]?.command == command)
        #expect(store.commandErrors.isEmpty)
        #expect(await environment.adapter.executionCallCount() == 1)

        let timedOut = await waitUntil(timeout: 1.5) {
            store.commandErrors[key]?.kind == .timedOut
        }
        #expect(timedOut)
        #expect(store.pendingCommands.isEmpty)
    }

    @Test func externallyApprovedAdapterFailureRethrowsAfterPopulatingPipelineError() async throws {
        let device = makePowerDevice(nativeID: "external-failure-power", power: false)
        let environment = try await makeSeededController(devices: [device])
        await environment.adapter.setBehavior(.fail)
        let testDefaults = makeTestUserDefaults()
        defer { cleanupTestUserDefaults(testDefaults.defaults, suiteName: testDefaults.suiteName) }
        let store = HomeStore(
            controller: environment.controller,
            favouritesPersistence: UserDefaultsDeviceFavouritesStore(userDefaults: testDefaults.defaults),
            pendingTimeout: 1,
            invalidationCoalescingInterval: 0.03
        )
        defer { store.stop() }
        await store.start()

        let key = PendingCommandKey(deviceID: device.id, control: .power)
        do {
            _ = try await store.executeExternallyApprovedCommand(.setPower(true), on: device.id)
            Issue.record("Expected externally approved adapter failure to throw")
        } catch let error as HomeCoreError {
            guard case .network = error else {
                Issue.record("Expected fake network failure, got \(error)")
                return
            }
        } catch {
            Issue.record("Expected HomeCoreError.network, got \(error)")
        }

        #expect(store.pendingCommands.isEmpty)
        #expect(store.commandErrors[key]?.kind == .failed)
        #expect(store.commandErrors[key]?.action == .tryAgain)
        #expect(store.devices.first?.state[.power]?.boolValue == false)
        #expect(await environment.adapter.executionCallCount() == 1)
    }

    @Test func externallyApprovedExecutionUsesBoundedTimeoutAndLateCompletionDoesNotClearTimeoutError() async throws {
        let device = makePowerDevice(nativeID: "external-timeout-power", power: false)
        let environment = try await makeSeededController(devices: [device])
        await environment.adapter.setBehavior(.hold)
        let testDefaults = makeTestUserDefaults()
        defer { cleanupTestUserDefaults(testDefaults.defaults, suiteName: testDefaults.suiteName) }
        let store = HomeStore(
            controller: environment.controller,
            favouritesPersistence: UserDefaultsDeviceFavouritesStore(userDefaults: testDefaults.defaults),
            pendingTimeout: 0.2,
            invalidationCoalescingInterval: 0.03
        )
        defer { store.stop() }
        await store.start()

        let key = PendingCommandKey(deviceID: device.id, control: .power)
        let executionTask = Task {
            try await store.executeExternallyApprovedCommand(.setPower(true), on: device.id)
        }
        let pendingStarted = await waitUntil(timeout: 1.0) {
            store.pendingCommands[key] != nil
        }
        #expect(pendingStarted)
        let executionStarted = await waitUntil(timeout: 1.0) {
            await environment.adapter.executionCallCount() == 1
        }
        #expect(executionStarted)

        let timedOut = await waitUntil(timeout: 1.0) {
            store.commandErrors[key]?.kind == .timedOut
        }
        #expect(timedOut)
        #expect(store.commandErrors[key]?.action == .verifyDeviceState)
        #expect(store.pendingCommands.isEmpty)

        await environment.adapter.releaseHeldExecution()
        let result = try await executionTask.value
        #expect(result.status == .completed)
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(store.pendingCommands.isEmpty)
        #expect(store.commandErrors[key]?.kind == .timedOut)
    }

    @Test func cancellationOfExternalAwaitDoesNotCancelExecutionOrPipelineReconciliation() async throws {
        let device = makePowerDevice(nativeID: "external-cancelled-await-power", power: false)
        let environment = try await makeSeededController(devices: [device])
        await environment.adapter.setBehavior(.hold)
        let testDefaults = makeTestUserDefaults()
        defer { cleanupTestUserDefaults(testDefaults.defaults, suiteName: testDefaults.suiteName) }
        let store = HomeStore(
            controller: environment.controller,
            favouritesPersistence: UserDefaultsDeviceFavouritesStore(userDefaults: testDefaults.defaults),
            pendingTimeout: 1.0,
            invalidationCoalescingInterval: 0.03
        )
        defer { store.stop() }
        await store.start()

        let key = PendingCommandKey(deviceID: device.id, control: .power)
        let executionTask = Task {
            try await store.executeExternallyApprovedCommand(.setPower(true), on: device.id)
        }
        let executionStarted = await waitUntil(timeout: 1.0) {
            await environment.adapter.executionCallCount() == 1
        }
        #expect(executionStarted)
        #expect(store.pendingCommands[key] != nil)

        executionTask.cancel()
        await environment.adapter.releaseHeldExecution()
        let result = try await executionTask.value
        #expect(result.status == .completed)

        let confirmed = await waitUntil(timeout: 1.0) {
            store.pendingCommands.isEmpty
                && store.devices.first?.state[.power]?.boolValue == true
        }
        #expect(confirmed)
        #expect(store.commandErrors.isEmpty)
        #expect(await environment.adapter.executionCallCount() == 1)
    }

    @Test func externallyApprovedValidationAndAvailabilityFailuresDoNotExecuteButPopulateStructuredErrors() async throws {
        let device = makePowerDevice(
            nativeID: "external-invalid-brightness",
            power: false,
            additionalCapabilities: [.brightness(BrightnessCapability())]
        )
        let environment = try await makeSeededController(devices: [device])
        let testDefaults = makeTestUserDefaults()
        defer { cleanupTestUserDefaults(testDefaults.defaults, suiteName: testDefaults.suiteName) }
        let store = HomeStore(
            controller: environment.controller,
            favouritesPersistence: UserDefaultsDeviceFavouritesStore(userDefaults: testDefaults.defaults),
            invalidationCoalescingInterval: 0.03
        )
        defer { store.stop() }
        await store.start()

        do {
            _ = try await store.executeExternallyApprovedCommand(.setBrightness(percent: 150), on: device.id)
            Issue.record("Expected externally approved invalid brightness to throw")
        } catch let error as CommandValidationError {
            guard case .invalidValue = error else {
                Issue.record("Expected invalid-value validation error, got \(error)")
                return
            }
        } catch {
            Issue.record("Expected CommandValidationError, got \(error)")
        }
        let invalidKey = PendingCommandKey(deviceID: device.id, control: .brightness)
        #expect(store.commandErrors[invalidKey]?.kind == .invalidValue)
        #expect(store.commandErrors[invalidKey]?.action == .adjustCommand)
        #expect(store.pendingCommands.isEmpty)

        let missingDeviceID = DeviceID(integrationID: "fake", nativeID: "missing")
        do {
            _ = try await store.executeExternallyApprovedCommand(.setPower(true), on: missingDeviceID)
            Issue.record("Expected externally approved unavailable device to throw")
        } catch let error as HomeCoreError {
            guard case .deviceUnavailable = error else {
                Issue.record("Expected device-unavailable error, got \(error)")
                return
            }
        } catch {
            Issue.record("Expected HomeCoreError.deviceUnavailable, got \(error)")
        }
        let missingKey = PendingCommandKey(deviceID: missingDeviceID, control: .power)
        #expect(store.commandErrors[missingKey]?.kind == .deviceUnavailable)
        #expect(store.commandErrors[missingKey]?.action == .checkDeviceOrIntegration)
        #expect(store.pendingCommands.isEmpty)
        #expect(await environment.adapter.executionCallCount() == 0)
    }
}
