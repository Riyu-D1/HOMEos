import Foundation
import HomeAppCore
import HomeCore
import Testing
@testable import HOMEos

/// Pure presentation tests for the F4 shell. They intentionally avoid SwiftUI
/// rendering and simulator timing: inputs are fixed snapshots and assertions
/// cover grouping, copy, navigation decisions and sample-data provenance.
struct ShellPresentationTests {

    private func liveSampleSnapshot() -> ShellSnapshot {
        var snapshot = ShellSampleData.snapshot()
        snapshot.mode = .live
        return snapshot
    }

    private func presentation(for snapshot: ShellSnapshot) -> ShellPresentation {
        ShellPresentationFactory.makePresentation(snapshot: snapshot)
    }

    private func tile(named name: String, in presentation: ShellPresentation) -> DeviceTilePresentation? {
        ([presentation.dashboard.favourites] + presentation.dashboard.rooms)
            .flatMap(\.tiles)
            .first { $0.device.name == name }
    }

    @Test func dashboardPackingKeepsEveryTileOnceAndPreservesRoomOrder() {
        let dashboard = ShellSampleData.presentation.dashboard
        let sections = [dashboard.favourites] + dashboard.rooms
        let expected = sections.flatMap(\.tiles).map(\.id)
        for columns in 1...4 {
            let rows = dashboard.sectionRows(columns: columns)
            let visible = rows.flatMap { $0 }
            #expect(visible.flatMap(\.tiles).map(\.id) == expected)
            #expect(visible.map(\.id) == sections.filter { !$0.onlyFavouritesRemain }.map(\.id))
            for row in rows {
                #expect(row.reduce(0) { $0 + $1.columnSpan(columns) } <= columns)
            }
        }
    }

    // MARK: Summary capsules

    @Test func summaryCapsulesAreTruthfulAndCapabilityDriven() throws {
        let presentation = ShellSampleData.presentation
        #expect(presentation.dashboard.capsules.map(\.kind) == [.climate, .lights, .securityCamera, .integrations])

        let climate = try #require(presentation.dashboard.capsules.first { $0.kind == .climate })
        #expect(climate.valueText == "1 heating active")
        // The deterministic hot-water receiver is also a climate device; it
        // remains separate from the unavailable garden sensor count.
        #expect(climate.detailText == "3 devices · 1 not up to date")
        #expect(climate.tone == .warning)

        let lights = try #require(presentation.dashboard.capsules.first { $0.kind == .lights })
        // Kitchen and bedroom have evidenced lighting capabilities. The porch
        // light's power-only sample capability is deliberately not guessed as a
        // light merely from its product name/model.
        #expect(lights.valueText == "1 of 2 on")
        #expect(lights.detailText == nil)
        #expect(lights.tone == .success)

        let security = try #require(presentation.dashboard.capsules.first { $0.kind == .securityCamera })
        #expect(security.valueText == "Nothing to report")
        #expect(security.detailText == "1 device")
        // Absence of reported attention is not positive proof of safety, so it
        // remains neutral rather than success-green.
        #expect(security.tone == .neutral)

        let integrations = try #require(presentation.dashboard.capsules.first { $0.kind == .integrations })
        #expect(integrations.valueText == "1 degraded")
        #expect(integrations.detailText == "Some features are limited.")
        #expect(integrations.tone == .warning)
    }

    @Test func securitySummaryReportsOnlyFreshEvidenceBackedAttention() throws {
        var snapshot = liveSampleSnapshot()
        var devices = snapshot.devices
        guard let doorbellIndex = devices.firstIndex(where: { $0.id == SampleHomeData.frontDoorbell.id }) else {
            Issue.record("sample doorbell missing")
            return
        }
        devices[doorbellIndex].state[.motionDetected] = .bool(true)
        var uncertainContact = SampleHomeData.gardenSensorUnknown
        uncertainContact.id = "sample.tapo:contact"
        uncertainContact.capabilities = [.contactSensor(ContactSensorCapability())]
        uncertainContact.state[.contactOpen] = .bool(true)
        // This contact remains connectivity-unknown, so its cached open value
        // must not become current security attention merely because it exists.
        devices.append(uncertainContact)
        snapshot.devices = devices

        let security = try #require(presentation(for: snapshot).dashboard.capsules.first { $0.kind == .securityCamera })
        #expect(security.valueText == "1 device reporting motion · 1 unavailable")
        #expect(security.tone == .warning)
    }

    @Test func securitySummaryReportsUnavailableCameraEvenWithoutPersistentAttentionSensor() throws {
        var snapshot = liveSampleSnapshot()
        var devices = snapshot.devices
        guard let doorbellIndex = devices.firstIndex(where: { $0.id == SampleHomeData.frontDoorbell.id }) else {
            Issue.record("sample doorbell missing")
            return
        }
        devices[doorbellIndex].connectivity = .offline
        devices[doorbellIndex].metadata["ring.connection"] = "offline"
        snapshot.devices = devices

        let security = try #require(presentation(for: snapshot).dashboard.capsules.first { $0.kind == .securityCamera })
        #expect(security.valueText == "1 unavailable")
        #expect(security.tone == .warning)
        #expect(tile(named: "Front Doorbell", in: presentation(for: snapshot))?.stateText == "Offline · Ring reports disconnected")
    }

    @Test func securitySummaryDoesNotInventAttentionWhenPersistentStateIsMissing() throws {
        var snapshot = liveSampleSnapshot()
        var contactWithoutState = SampleHomeData.gardenSensorUnknown
        contactWithoutState.id = "sample.tapo:contact"
        contactWithoutState.capabilities = [.contactSensor(ContactSensorCapability())]
        contactWithoutState.connectivity = .online
        contactWithoutState.state[.contactOpen] = nil
        snapshot.devices.append(contactWithoutState)

        let security = try #require(presentation(for: snapshot).dashboard.capsules.first { $0.kind == .securityCamera })
        #expect(security.valueText == "1 state unknown")
        #expect(security.tone == .warning)
    }

    @Test func degradedRingEventHistoryMakesSecurityAttentionUncertaintyExplicit() throws {
        var snapshot = liveSampleSnapshot()
        snapshot.adapterHealth[SampleHomeData.ringIntegrationID] = AdapterHealth(
            state: .degraded,
            message: "raw endpoint implementation detail must not be copied",
            affectedCapabilities: [.motionEvents, .dingEvents]
        )

        let security = try #require(presentation(for: snapshot).dashboard.capsules.first { $0.kind == .securityCamera })
        #expect(security.valueText == "History may lag")
        #expect(security.tone == .warning)
        #expect(!security.valueText.contains("endpoint"))
        #expect(security.detailText?.contains("endpoint") != true)
    }

    @Test func degradedRingCameraMediaDoesNotHideSecurityEventHistoryUncertainty() throws {
        var snapshot = liveSampleSnapshot()
        snapshot.adapterHealth[SampleHomeData.ringIntegrationID] = AdapterHealth(
            state: .degraded,
            affectedCapabilities: [.camera, .motionEvents, .dingEvents]
        )

        let security = try #require(presentation(for: snapshot).dashboard.capsules.first { $0.kind == .securityCamera })
        #expect(security.valueText == "History may lag")
        #expect(security.tone == .warning)
    }

    @Test func degradedPersistentSecurityCapabilityMakesStateUncertaintyExplicit() throws {
        var snapshot = liveSampleSnapshot()
        var motionSensor = SampleHomeData.gardenSensorUnknown
        motionSensor.id = "sample.tapo:motion-sensor"
        motionSensor.capabilities = [.motionSensor(MotionSensorCapability())]
        motionSensor.connectivity = .online
        motionSensor.state[.motionDetected] = .bool(false)
        snapshot.devices.append(motionSensor)
        snapshot.adapterHealth[SampleHomeData.tapoIntegrationID] = AdapterHealth(
            state: .degraded,
            message: "raw endpoint implementation detail must not be copied",
            affectedCapabilities: [.motionSensor]
        )

        let security = try #require(presentation(for: snapshot).dashboard.capsules.first { $0.kind == .securityCamera })
        #expect(security.valueText == "Security state uncertain")
        #expect(security.tone == .warning)
        #expect(!security.valueText.contains("endpoint"))
    }

    @Test func degradedIntegrationSummaryUsesStructuredAffectedCapabilitiesNotRawMessage() throws {
        var snapshot = liveSampleSnapshot()
        snapshot.adapterHealth[SampleHomeData.ringIntegrationID] = AdapterHealth(
            state: .degraded,
            message: "raw endpoint implementation detail must not be copied",
            affectedCapabilities: [.motionEvents, .dingEvents]
        )

        let integrations = try #require(presentation(for: snapshot).dashboard.capsules.first { $0.kind == .integrations })
        #expect(integrations.valueText == "1 degraded · event history uncertain")
        #expect(integrations.detailText == nil)
        #expect(!integrations.valueText.contains("endpoint"))
        #expect(integrations.tone == .warning)
    }

    @Test func degradedRingNativeBaselineCombinesCameraMediaAndEventHistoryUncertainty() throws {
        var snapshot = liveSampleSnapshot()
        snapshot.adapterHealth[SampleHomeData.ringIntegrationID] = AdapterHealth(
            state: .degraded,
            message: "raw endpoint implementation detail must not be copied",
            affectedCapabilities: [.camera, .motionEvents, .dingEvents]
        )

        let integrations = try #require(presentation(for: snapshot).dashboard.capsules.first { $0.kind == .integrations })
        #expect(integrations.valueText == "1 degraded · camera media and event history uncertain")
        #expect(!integrations.valueText.contains("endpoint"))
        #expect(integrations.tone == .warning)
    }

    @Test func partialRingEventStreamDegradationKeepsPreciseCapabilityName() throws {
        var snapshot = liveSampleSnapshot()
        snapshot.adapterHealth[SampleHomeData.ringIntegrationID] = AdapterHealth(
            state: .degraded,
            affectedCapabilities: [.motionEvents]
        )

        let integrations = try #require(presentation(for: snapshot).dashboard.capsules.first { $0.kind == .integrations })
        #expect(integrations.valueText == "1 degraded · motion history uncertain")
    }

    @Test func singleSignInNeedKeepsSpecificCopyWhenNoConcurrentDegradationExists() throws {
        var snapshot = liveSampleSnapshot()
        snapshot.adapterHealth[SampleHomeData.tapoIntegrationID] = AdapterHealth(state: .needsAuthentication)
        snapshot.adapterHealth[SampleHomeData.hiveIntegrationID] = AdapterHealth(state: .ready)
        snapshot.adapterHealth[SampleHomeData.ringIntegrationID] = AdapterHealth(state: .ready)

        let integrations = try #require(presentation(for: snapshot).dashboard.capsules.first { $0.kind == .integrations })
        #expect(integrations.valueText == "1 sign-in needed")
        #expect(integrations.detailText == "User action required.")
        #expect(integrations.tone == .critical)
    }

    @Test func mixedSignInNeedAndDegradedIntegrationHealthKeepsBothStatesVisible() throws {
        var snapshot = liveSampleSnapshot()
        snapshot.adapterHealth[SampleHomeData.tapoIntegrationID] = AdapterHealth(state: .needsAuthentication)
        snapshot.adapterHealth[SampleHomeData.hiveIntegrationID] = AdapterHealth(state: .ready)
        snapshot.adapterHealth[SampleHomeData.ringIntegrationID] = AdapterHealth(
            state: .degraded,
            affectedCapabilities: [.motionEvents, .dingEvents]
        )

        let integrations = try #require(presentation(for: snapshot).dashboard.capsules.first { $0.kind == .integrations })
        #expect(integrations.valueText == "1 needs attention · 1 degraded · event history uncertain")
        #expect(integrations.detailText == "User action required.")
        #expect(integrations.tone == .critical)
    }

    @Test func integrationHealthNeverCountsBlockingCachedStateAsReady() throws {
        var snapshot = liveSampleSnapshot()
        snapshot.adapterHealth = [
            SampleHomeData.tapoIntegrationID: AdapterHealth(state: .offline),
            SampleHomeData.hiveIntegrationID: AdapterHealth(state: .needsAuthentication),
            SampleHomeData.ringIntegrationID: AdapterHealth(state: .ready)
        ]

        let integrations = try #require(presentation(for: snapshot).dashboard.capsules.first { $0.kind == .integrations })
        #expect(integrations.valueText == "2 need attention")
        #expect(integrations.tone == .critical)
    }

    @Test func instanceLessAdapterHealthRemainsVisibleWhenIntegrationRowsAreAbsent() throws {
        var snapshot = liveSampleSnapshot()
        snapshot.integrations = []
        snapshot.adapterHealth = [
            SampleHomeData.ringIntegrationID: AdapterHealth(
                state: .degraded,
                affectedCapabilities: [.motionEvents, .dingEvents]
            )
        ]

        let integrations = try #require(presentation(for: snapshot).dashboard.capsules.first { $0.kind == .integrations })
        #expect(integrations.valueText == "1 degraded · event history uncertain")
        #expect(integrations.tone == .warning)
    }

    // MARK: State precedence and tile copy

    @Test func tileStatePrecedenceKeepsOfflineStaleAndUnknownNeutral() throws {
        let presentation = presentation(for: liveSampleSnapshot())

        let kitchen = try #require(tile(named: "Kitchen Lamp", in: presentation))
        #expect(kitchen.visualState == .on)
        #expect(kitchen.stateText == "On · 68%")

        let office = try #require(tile(named: "Office Plug", in: presentation))
        #expect(office.visualState == .off)
        #expect(office.stateText == "Offline · last known On")
        #expect(office.accessibilityValue == office.stateText)

        let porch = try #require(tile(named: "Porch Light", in: presentation))
        #expect(porch.visualState == .off)
        #expect(porch.stateText == "May be stale · last known On")

        let garden = try #require(tile(named: "Garden Sensor", in: presentation))
        #expect(garden.visualState == .off)
        #expect(garden.stateText == "State unknown")

        let unsupported = try #require(tile(named: "Tapo C200", in: presentation))
        #expect(unsupported.visualState == .off)
        #expect(unsupported.stateText == "Unsupported device")

        let thermostat = try #require(tile(named: "Hall Thermostat", in: presentation))
        #expect(thermostat.visualState == .on)
        #expect(thermostat.stateText == "Heating · 19.5°C")
    }

    @Test func pendingTileUsesRequestedStateOnlyAsUnconfirmedOverlayCopy() throws {
        var snapshot = liveSampleSnapshot()
        let key = PendingCommandKey(deviceID: SampleHomeData.bedroomLampOff.id, control: .power)
        let started = SampleHomeData.referenceDate
        snapshot.pendingCommands[key] = PendingCommand(
            key: key,
            command: .setPower(true),
            startedAt: started,
            timeoutAt: started.addingTimeInterval(10)
        )
        let presentation = presentation(for: snapshot)
        let bedroom = try #require(tile(named: "Bedroom Lamp", in: presentation))

        #expect(bedroom.visualState == .pending(requestedActive: true))
        #expect(bedroom.stateText == "Last confirmed Off")
        #expect(bedroom.accessibilityValue == "Turning on, not yet confirmed")
        #expect(bedroom.pendingRequestedPower == true)
        #expect(bedroom.bodyAction == .detail(.pendingCommand))
        // The authoritative device value in the tile model remains the old
        // confirmed state; only the separate pending command carries the request.
        #expect(bedroom.device.state[.power]?.boolValue == false)
    }

    // MARK: Power versus detail decisions

    @Test func tileBodyUsesPowerOnlyForWritableCurrentlyAvailablePower() throws {
        let presentation = presentation(for: liveSampleSnapshot())

        // Lights open their controls instead of toggling (Apple Home style).
        let kitchen = try #require(tile(named: "Kitchen Lamp", in: presentation))
        #expect(kitchen.bodyAction == .detail(.lightControls))
        #expect(kitchen.accessibilityHint == "Opens controls")
        let bedroom = try #require(tile(named: "Bedroom Lamp", in: presentation))
        #expect(bedroom.bodyAction == .detail(.lightControls))

        // A power-only plug keeps tap-to-toggle.
        let plug = try #require(tile(named: "Washing Machine Plug", in: presentation))
        guard case .power(let plugCommand) = plug.bodyAction else {
            Issue.record("Expected current writable power-only plug to use quick power")
            return
        }
        #expect(plugCommand == .setPower(false))

        let office = try #require(tile(named: "Office Plug", in: presentation))
        #expect(office.bodyAction == .detail(.powerUnavailable))

        let thermostat = try #require(tile(named: "Hall Thermostat", in: presentation))
        #expect(thermostat.bodyAction == .detail(.noWritablePower))
    }

    @Test func readOnlyPowerAndSampleModeOpenDetailRatherThanPretendingControl() throws {
        var readOnlyLamp = SampleHomeData.bedroomLampOff
        readOnlyLamp.capabilities = [.power(PowerCapability(isWritable: false))]
        readOnlyLamp.state[.power] = .bool(true)
        var snapshot = liveSampleSnapshot()
        snapshot.devices = snapshot.devices.map { $0.id == readOnlyLamp.id ? readOnlyLamp : $0 }
        var presentation = presentation(for: snapshot)
        var bedroom = try #require(tile(named: "Bedroom Lamp", in: presentation))
        #expect(bedroom.bodyAction == .detail(.noWritablePower))
        #expect(bedroom.visualState == .on)

        presentation = ShellSampleData.presentation
        bedroom = try #require(tile(named: "Bedroom Lamp", in: presentation))
        #expect(bedroom.bodyAction == .detail(.readOnlySample))
    }


    @Test func knownBulbIdentityOpensDetailEvenBeforeLightCapabilitiesReport() {
        // A Tapo L530/L900 bulb whose first snapshot only carries power must
        // still be a light (body tap opens detail), never a tap-to-toggle plug.
        var bulb = SampleHomeData.bedroomLampOff
        bulb.capabilities = [.power(PowerCapability())]
        bulb.state[.power] = .bool(false)
        bulb.metadata = ["tapo.deviceType": "SMART.TAPOBULB", "host": "192.0.2.10"]
        let bulbTile = ShellPresentationFactory.makeTilePresentation(
            device: bulb,
            snapshot: liveSampleSnapshot(),
            roomNames: [:]
        )
        #expect(bulbTile.bodyAction == .detail(.lightControls))
        #expect(bulbTile.accentCategory == .lights)
        #expect(ShellPresentationFactory.isLightCapable(bulb))

        // Hive Active Light products use the same identity rule.
        var hiveLight = SampleHomeData.bedroomLampOff
        hiveLight.integrationID = SampleHomeData.hiveIntegrationID
        hiveLight.capabilities = [.power(PowerCapability())]
        hiveLight.metadata = ["hive.productType": "warmwhitelight"]
        #expect(ShellPresentationFactory.isLightCapable(hiveLight))

        // A P100 (Tapo plug) stays tap-to-toggle even if a model name hints
        // at lighting; plugs are never lights.
        var plug = SampleHomeData.kitchenLampOn
        plug.capabilities = [.power(PowerCapability())]
        plug.model = "P100"
        plug.state[.power] = .bool(true)
        plug.metadata = ["tapo.deviceType": "SMART.TAPOPLUG"]
        #expect(!ShellPresentationFactory.isLightCapable(plug))
        let plugTile = ShellPresentationFactory.makeTilePresentation(
            device: plug,
            snapshot: liveSampleSnapshot(),
            roomNames: [:]
        )
        guard case .power(let command) = plugTile.bodyAction else {
            Issue.record("Expected P100 plug body tap to toggle power")
            return
        }
        #expect(command == .setPower(false))

        // Only the documented supported light models are recognised by model.
        var unsupportedBulb = plug
        unsupportedBulb.metadata = [:]
        unsupportedBulb.model = "L530E"
        #expect(ShellPresentationFactory.isLightCapable(unsupportedBulb))
        unsupportedBulb.model = "HS100"
        #expect(!ShellPresentationFactory.isLightCapable(unsupportedBulb))
    }

    @Test func detailAndTileShareOneAvailabilityDecisionAndGateControls() throws {
        var snapshot = liveSampleSnapshot()
        let tapoID = SampleHomeData.kitchenLampOn.integrationID
        snapshot.adapterHealth[tapoID] = AdapterHealth(state: .offline, message: "offline")
        let rendered = presentation(for: snapshot)

        let lampTile = try #require(tile(named: "Kitchen Lamp", in: rendered))
        #expect(lampTile.availability == .offline)
        #expect(lampTile.bodyAction == .detail(.powerUnavailable))

        let detail = try #require(rendered.detailsByDeviceID[SampleHomeData.kitchenLampOn.id])
        #expect(detail.availability == .offline)
        #expect(!detail.availability.canControl)
        #expect(DeviceAvailability.resolve(
            device: SampleHomeData.kitchenLampOn,
            adapterHealth: snapshot.adapterHealth[tapoID]
        ) == detail.availability)

        // Unsupported adapter health is distinct from offline and never
        // permits control.
        var unsupported = liveSampleSnapshot()
        unsupported.adapterHealth[tapoID] = AdapterHealth(state: .unsupported)
        let unsupportedDetail = try #require(presentation(for: unsupported).detailsByDeviceID[SampleHomeData.kitchenLampOn.id])
        #expect(unsupportedDetail.availability == .unsupported)
        #expect(!unsupportedDetail.availability.canControl)
    }

    @Test func invalidVendorBoundsAreRejectedBySharedValidator() {
        #expect(DeviceCapabilityBounds.isValidIncreasing(5, 30))
        #expect(!DeviceCapabilityBounds.isValidIncreasing(30, 5))
        #expect(!DeviceCapabilityBounds.isValidIncreasing(20, 20))
        #expect(!DeviceCapabilityBounds.isValidIncreasing(Double.nan, 30))
        #expect(!DeviceCapabilityBounds.isValidIncreasing(5, Double.infinity))
        #expect(!DeviceCapabilityBounds.isValidIncreasing(2700, 2700))
        #expect(DeviceCapabilityBounds.isValidIncreasing(2700, 6500))
        #expect(DeviceCapabilityBounds.isValidInclusiveRange(0, 100, step: 1))
        #expect(!DeviceCapabilityBounds.isValidInclusiveRange(0, 100, step: 0))
    }

    // MARK: Detail inputs and execution state

    @Test func detailPresentationSuppliesCanonicalInputsAndSingularExecutionState() throws {
        var snapshot = liveSampleSnapshot()
        let key = PendingCommandKey(deviceID: SampleHomeData.bedroomLampOff.id, control: .power)
        snapshot.pendingCommands[key] = PendingCommand(
            key: key,
            command: .setPower(true),
            startedAt: SampleHomeData.referenceDate,
            timeoutAt: SampleHomeData.referenceDate.addingTimeInterval(10)
        )

        let rendered = presentation(for: snapshot)
        let bedroomDetail = try #require(rendered.detailsByDeviceID[SampleHomeData.bedroomLampOff.id])
        #expect(bedroomDetail.device == SampleHomeData.bedroomLampOff)
        #expect(bedroomDetail.roomName == "Bedroom")
        #expect(bedroomDetail.integrationKind == .tapo)
        #expect(bedroomDetail.now == snapshot.generatedAt)
        #expect(bedroomDetail.isFavourite == false)
        #expect(bedroomDetail.sampleNotice == nil)
        #expect(bedroomDetail.executionState.isExecuting)
        #expect(bedroomDetail.executionState.pendingCommand == .setPower(true))
        #expect(bedroomDetail.executionState.pendingCopy(for: .power) == "Turning on…")
        #expect(bedroomDetail.commandFailure == nil)
    }

    @Test func detailPresentationDerivesRingEventsAndSampleTruthfulness() throws {
        let presentation = ShellSampleData.presentation
        let doorbellDetail = try #require(presentation.detailsByDeviceID[SampleHomeData.frontDoorbell.id])

        #expect(doorbellDetail.integrationKind == .ring)
        #expect(tile(named: "Front Doorbell", in: presentation)?.integrationKind == .ring)
        #expect(doorbellDetail.events.map(\.kind) == [.motion])
        #expect(doorbellDetail.events.first?.summary?.contains("delayed history") == true)
        #expect(doorbellDetail.events.first?.occurredAt == SampleHomeData.referenceDate.addingTimeInterval(-120))

        let sampleKitchen = try #require(presentation.detailsByDeviceID[SampleHomeData.kitchenLampOn.id])
        #expect(sampleKitchen.sampleNotice?.contains("read-only") == true)
        #expect(sampleKitchen.isFavourite)
        // Sample mode must not fake a pending or successful execution state;
        // the sheet intercepts proposals with explicit read-only copy instead.
        #expect(sampleKitchen.executionState == .idle)
    }

    @Test func detailFailureUsesStructuredCanonicalCopyAndNeverBackendDetail() throws {
        var snapshot = liveSampleSnapshot()
        let key = PendingCommandKey(deviceID: SampleHomeData.kitchenLampOn.id, control: .power)
        snapshot.commandErrors[key] = CommandErrorState(
            key: key,
            command: .setPower(true),
            kind: .timedOut,
            action: .verifyDeviceState,
            detail: "raw-token-or-endpoint-must-not-appear"
        )

        let detail = try #require(presentation(for: snapshot).detailsByDeviceID[SampleHomeData.kitchenLampOn.id])
        let failure = try #require(detail.commandFailure)
        #expect(failure.copy == "HOMEos couldn’t confirm “Turn on Kitchen Lamp”. Check the device state before trying again.")
        #expect(!failure.copy.contains("raw-token"))
        #expect(failure.canRetry)
        #expect(detail.executionState.failureCopy == failure.copy)
        #expect(!detail.executionState.isExecuting)
    }

    @Test func detailFailureDisablesRetryOnlyWhenUserMustAdjustTheCommand() throws {
        var snapshot = liveSampleSnapshot()
        let key = PendingCommandKey(deviceID: SampleHomeData.kitchenLampOn.id, control: .power)
        snapshot.commandErrors[key] = CommandErrorState(
            key: key,
            command: .setPower(true),
            kind: .unsupportedCapability,
            action: .adjustCommand,
            detail: "adapter detail"
        )

        let failure = try #require(presentation(for: snapshot).detailsByDeviceID[SampleHomeData.kitchenLampOn.id]?.commandFailure)
        #expect(failure.canRetry == false)
        #expect(failure.copy.contains("Nothing was sent"))
    }

    @Test func sensitiveConfirmationPreservesExactProposalCopyAndRequestIdentity() {
        let device = SampleHomeData.hallThermostat
        let command = DeviceCommand.setThermostatMode(.off)
        let proposal = DeviceCommandProposalFactory.make(device: device, command: command)
        let request = SensitiveCommandRequest(
            key: PendingCommandKey(deviceID: device.id, control: command.capabilityKind),
            command: command
        )

        let confirmation = ShellSensitiveCommandConfirmation.make(request: request, proposal: proposal)
        #expect(proposal.requiresConfirmation)
        #expect(confirmation.requestID == request.id)
        #expect(confirmation.title == "Set Hall Thermostat heating mode to Off?")
        #expect(confirmation.title == proposal.confirmationTitle)
        #expect(confirmation.message == proposal.confirmationMessage)
        #expect(confirmation.actionTitle == proposal.confirmationActionTitle)
    }

    @MainActor @Test func shellActionsRouteSensitiveApprovalAndCancellationIDsUnmodified() {
        let requestID = UUID()
        let key = PendingCommandKey(deviceID: SampleHomeData.hallThermostat.id, control: .thermostat)
        let pending = PendingCommand(
            key: key,
            command: .setThermostatMode(.off),
            startedAt: SampleHomeData.referenceDate,
            timeoutAt: SampleHomeData.referenceDate.addingTimeInterval(10)
        )
        var approvedID: UUID?
        var cancelledID: UUID?
        let actions = ShellActions(
            submit: { _, _ in .duplicate(pending) },
            toggleFavourite: { _ in true },
            clearError: { _ in },
            approveSensitive: { id in
                approvedID = id
                return .started(pending)
            },
            cancelSensitive: { id in
                cancelledID = id
                return true
            }
        )

        #expect(actions.approveSensitiveCommand(id: requestID) == .started(pending))
        #expect(actions.cancelSensitiveCommand(id: requestID))
        #expect(approvedID == requestID)
        #expect(cancelledID == requestID)

        let readOnly = ShellActions.readOnly()
        #expect(readOnly.isReadOnly)
        #expect(readOnly.submitCommand(.setPower(true), on: SampleHomeData.kitchenLampOn.id) == nil)
    }

    // MARK: Command error copy

    @Test func commandErrorCopyIsStructuredHonestAndDoesNotExposeBackendDetail() throws {
        var snapshot = liveSampleSnapshot()
        let key = PendingCommandKey(deviceID: SampleHomeData.kitchenLampOn.id, control: .power)
        snapshot.commandErrors[key] = CommandErrorState(
            key: key,
            command: .setPower(true),
            kind: .failed,
            action: .tryAgain,
            detail: "raw-token-or-endpoint-must-not-appear"
        )
        let presentation = presentation(for: snapshot)
        let kitchen = try #require(tile(named: "Kitchen Lamp", in: presentation))
        let error = try #require(kitchen.commandErrorPresentation)

        #expect(error.title == "Command failed")
        #expect(error.message == "Couldn’t turn on Kitchen Lamp. Try again.")
        #expect(error.canRetry)
        #expect(!error.message.contains("raw-token"))
    }

    // MARK: Room/favourite grouping integration

    @Test func roomAndFavouriteGroupingIntegratesHomeAppCoreOrganization() throws {
        var snapshot = ShellSampleData.snapshot()
        snapshot.favouriteDeviceIDs.insert(DeviceID(rawValue: "sample.deleted-device"))
        let emptyRoom = Room(
            id: "sample.room.empty",
            homeID: SampleHomeData.home.id,
            name: "Empty",
            sortOrder: 5
        )
        snapshot.rooms.append(emptyRoom)
        let presentation = presentation(for: snapshot)

        #expect(presentation.favourites.tiles.map(\.id) == [SampleHomeData.kitchenLampOn.id])
        #expect(presentation.favourites.countText == "1 device")
        #expect(presentation.favourites.footnoteText == "Stored only in this app on this iPad.")

        let roomTitles = presentation.dashboard.rooms.map(\.title)
        #expect(roomTitles == ["Kitchen", "Bedroom", "Hall", "Office", "Outside", "Empty", "Unassigned"])
        let kitchen = try #require(presentation.dashboard.rooms.first { $0.title == "Kitchen" })
        // The favourite tile is useful in the top section but is not duplicated
        // into its room group; room grouping is explicitly for non-favourites.
        #expect(kitchen.tiles.isEmpty)
        #expect(kitchen.countText == "In Favourites")
        #expect(kitchen.emptyText == "Devices assigned to Kitchen are shown in Favourites.")
        let office = try #require(presentation.dashboard.rooms.first { $0.title == "Office" })
        #expect(office.tiles.map(\.device.name) == ["Office Plug", "Washing Machine Plug"])
        #expect(office.countText == "2 devices")

        let empty = try #require(presentation.dashboard.rooms.first { $0.title == "Empty" })
        #expect(empty.tiles.isEmpty)
        #expect(empty.emptyText == "No devices in Empty yet.")

        let unassigned = try #require(presentation.dashboard.rooms.first { $0.title == "Unassigned" })
        #expect(unassigned.tiles.map(\.device.name) == ["Garden Sensor", "Tapo C200"])
        #expect(presentation.sidebarRooms.count == 7)
        #expect(presentation.sidebarRooms.first { $0.title == "Kitchen" }?.deviceCount == 1)
        #expect(presentation.sidebarRooms.last?.title == "Unassigned")
    }

    // MARK: Navigation selection behavior

    @Test func roomNavigationKeepsDashboardAndOnlyChangesFocus() {
        let key = RoomGroupKey.room(RoomID(rawValue: "sample.room.kitchen"))
        #expect(ShellNavigationPresentation.detailKind(for: nil) == .dashboard(focus: nil))
        #expect(ShellNavigationPresentation.detailKind(for: .dashboard) == .dashboard(focus: nil))
        #expect(ShellNavigationPresentation.detailKind(for: .room(key)) == .dashboard(focus: key))
        #expect(ShellNavigationPresentation.detailKind(for: .favourites) == .favourites)
        #expect(ShellNavigationPresentation.detailKind(for: .activity) == .activity)
        #expect(ShellNavigationPresentation.detailKind(for: .integrations) == .integrations)
        #expect(ShellNavigationPresentation.detailKind(for: .settings) == .settings)
        #expect(ShellNavigationPresentation.fixedDestinations == [.dashboard, .favourites, .activity, .integrations, .settings])
        #expect(ShellPresentationFactory.sectionID(for: key) == "room.sample.room.kitchen")
        #expect(ShellPresentationFactory.sectionID(for: .unassigned) == "room.unassigned")
    }

    @Test func roomJumpAssistiveCopyNamesTheFocusedDashboardSection() {
        let presentation = ShellSampleData.presentation.dashboard
        let kitchenKey = RoomGroupKey.room(RoomID(rawValue: "sample.room.kitchen"))

        #expect(DashboardAccessibility.roomJumpAnnouncement(focusRoom: kitchenKey, presentation: presentation) == "Showing Kitchen")
        #expect(DashboardAccessibility.roomJumpAnnouncement(focusRoom: .unassigned, presentation: presentation) == "Showing Unassigned")
        #expect(DashboardAccessibility.roomJumpAnnouncement(focusRoom: nil, presentation: presentation) == "Showing Dashboard")

        let missingKey = RoomGroupKey.room(RoomID(rawValue: "sample.room.missing"))
        #expect(DashboardAccessibility.roomJumpAnnouncement(focusRoom: missingKey, presentation: presentation) == "Showing Dashboard")
    }

    @Test func dashboardScrollAnimationIsDisabledOnlyForReduceMotion() {
        #expect(DashboardAccessibility.disablesScrollAnimation(reduceMotion: true))
        #expect(DashboardAccessibility.disablesScrollAnimation(reduceMotion: false) == false)
    }

    // MARK: Activity timeline and integrations inputs

    @Test func activityTimelineUsesReusableMapperAndSnapshotReferenceDate() throws {
        var snapshot = ShellSampleData.snapshot()
        let now = snapshot.generatedAt
        snapshot.recentActivity = [
            HomeEvent(
                kind: .deviceStateChanged,
                occurredAt: now.addingTimeInterval(-10),
                summary: "live-only state invalidation"
            ),
            HomeEvent(
                kind: .commandCompleted,
                occurredAt: now.addingTimeInterval(-5 * 60),
                summary: "command completed"
            )
        ]

        let model = presentation(for: snapshot).activityTimeline
        #expect(model.liveOnlyInvalidationCount == 1)
        guard case .sections(let sections) = model.content else {
            Issue.record("Expected durable activity sections")
            return
        }
        let row = try #require(sections.flatMap(\.rows).first)
        #expect(row.kind == .commandCompleted)
        #expect(row.title == "Command completed.")
        #expect(row.timeText == "5 min ago")
    }

    @Test func activityCopyDoesNotExposeAdapterIdentifiersOrDiagnosticDetail() throws {
        var snapshot = ShellSampleData.snapshot()
        snapshot.integrations = []
        let now = snapshot.generatedAt
        snapshot.recentActivity = [
            HomeEvent(
                kind: .adapterHealthChanged,
                integrationID: IntegrationID(rawValue: "ring.main"),
                occurredAt: now,
                summary: "Adapter ring.main is degraded",
                payload: ["state": .string(AdapterHealthState.degraded.rawValue)]
            ),
            HomeEvent(
                kind: .diagnostic,
                integrationID: IntegrationID(rawValue: "ring.main"),
                occurredAt: now,
                summary: "Refresh failed",
                payload: ["error": .string("token-or-endpoint")]
            )
        ]

        let model = presentation(for: snapshot).activityTimeline
        guard case .sections(let sections) = model.content else {
            Issue.record("Expected durable activity sections")
            return
        }
        let rows = sections.flatMap(\.rows)
        #expect(rows.count == 2)
        #expect(rows[0].title == "Ring is degraded.")
        #expect(!rows[0].title.contains("ring.main"))
        #expect(rows[1].title == "Diagnostic information was recorded. Technical detail is in Diagnostics.")
        #expect(!rows[1].title.contains("token-or-endpoint"))
    }

    @Test func adapterHealthActivityCopyUsesGrammaticalStateSpecificText() throws {
        var snapshot = ShellSampleData.snapshot()
        snapshot.recentActivity = [
            HomeEvent(
                kind: .adapterHealthChanged,
                integrationID: SampleHomeData.ringIntegrationID,
                occurredAt: snapshot.generatedAt,
                summary: "Adapter state changed",
                payload: ["state": .string(AdapterHealthState.needsAuthentication.rawValue)]
            )
        ]

        let model = presentation(for: snapshot).activityTimeline
        guard case .sections(let sections) = model.content else {
            Issue.record("Expected durable activity sections")
            return
        }
        #expect(sections.flatMap(\.rows).first?.title == "Sample Ring needs sign-in.")
    }

    @Test func sampleIntegrationsAreReusableRowsWithEveryWriteActionDisabled() throws {
        let state = try #require(ShellSampleData.presentation.readOnlyIntegrationListState)
        #expect(state.rows.map(\.kind) == [.tapo, .hive, .ring])
        #expect(state.rows.map(\.displayName) == ["Sample Tapo", "Sample Hive", "Sample Ring"])
        #expect(state.availableKinds.isEmpty)
        #expect(state.rows.allSatisfy { row in
            !row.actionAvailability.canRefresh &&
            !row.actionAvailability.canSignIn &&
            !row.actionAvailability.canSignOut &&
            !row.actionAvailability.canRemove &&
            row.actionAvailability.refreshDisabledReason?.contains("read-only") == true
        })

        let ring = try #require(state.rows.first { $0.kind == .ring })
        #expect(ring.health.state == .degraded)
        let detail = ShellSampleIntegrationPresentation.detailState(for: ring)
        #expect(detail.id == ring.id)
        #expect(detail.health == ring.health)
        #expect(detail.actionAvailability == ring.actionAvailability)
        #expect(detail.showsDiagnosticsAction)
    }

    @Test func integrationInvalidationInputTracksOnlyAuthoritativeSnapshotFields() {
        var snapshot = liveSampleSnapshot()
        snapshot.loadingState = LoadingState(refreshingIntegrationIDs: [SampleHomeData.ringIntegrationID])
        let input = presentation(for: snapshot).integrationInvalidationInput

        #expect(input.integrations == snapshot.integrations)
        #expect(input.adapterHealth == snapshot.adapterHealth)
        #expect(input.refreshingIntegrationIDs == [SampleHomeData.ringIntegrationID])
        #expect(presentation(for: snapshot).readOnlyIntegrationListState == nil)
    }

    @Test func dashboardEmptyStatesDistinguishSetupCheckingAndNoReportedDevices() {
        var snapshot = liveSampleSnapshot()
        snapshot.devices = []
        snapshot.integrations = []
        var rendered = presentation(for: snapshot)
        #expect(rendered.dashboard.emptyText?.contains("Sign in to an integration") == true)

        snapshot.integrations = [SampleHomeData.integrations[0]]
        snapshot.loadingState = LoadingState(refreshingIntegrationIDs: [SampleHomeData.tapoIntegrationID])
        rendered = presentation(for: snapshot)
        #expect(rendered.dashboard.emptyText?.contains("checking configured integrations") == true)

        snapshot.loadingState = LoadingState()
        rendered = presentation(for: snapshot)
        #expect(rendered.dashboard.emptyText?.contains("configured integrations") == true)
    }

    // MARK: Sample data truthfulness at the shell boundary

    @Test func sampleSnapshotIsDeterministicReadOnlyAndDoesNotFakeBackendCapabilities() throws {
        let snapshot = ShellSampleData.snapshot()
        #expect(snapshot.mode == .sampleReadOnly)
        #expect(snapshot.generatedAt == ShellSampleData.generatedAt)
        #expect(snapshot.favouriteDeviceIDs == [SampleHomeData.kitchenLampOn.id])

        for device in snapshot.devices {
            #expect(device.metadata["homeos.sample"] == "true")
            if case .camera(let camera)? = device.capability(.camera) {
                #expect(!camera.supportsLiveStream)
            }
        }
        for integration in snapshot.integrations {
            #expect(integration.displayName.hasPrefix("Sample "))
        }
        for event in snapshot.recentActivity {
            #expect(event.summary.contains("Sample"))
        }

        let presentation = ShellSampleData.presentation
        #expect(presentation.dashboard.sampleNotice?.contains("read-only") == true)
        let kitchen = try #require(tile(named: "Kitchen Lamp", in: presentation))
        #expect(kitchen.bodyAction == .detail(.readOnlySample))
    }

    // MARK: Layout seams

    @Test func shellLayoutUsesCompactSidebarWithoutATransitionalAskBarSeam() {
        #expect(ShellLayout.sidebarWidth >= 260)
        #expect(ShellLayout.sidebarWidth <= 280)
    }
    @Test func snapshotEqualityIgnoresGeneratedAtAsANonTickingPresentationInput() {
        let first = liveSampleSnapshot()
        var second = first
        second.generatedAt = first.generatedAt.addingTimeInterval(600)
        #expect(first == second)

        second.devices.removeFirst()
        #expect(first != second)
    }

    @Test func landscapeMiniDetailWidthKeepsFourStandardColumns() {
        let detailWidth: CGFloat = 1024 - ShellLayout.sidebarWidth
        let columns = TileGridLayout.columnCount(
            availableWidth: detailWidth,
            orientation: .landscape,
            isAccessibilityTextSize: false
        )
        #expect(columns == 4)
        #expect(TileGridLayout.tileWidth(availableWidth: detailWidth, columns: columns) >= Theme.Tile.minimumWidth)

        let accessibilityColumns = TileGridLayout.columnCount(
            availableWidth: detailWidth,
            orientation: .landscape,
            isAccessibilityTextSize: true
        )
        #expect(accessibilityColumns == 1)
    }

    @Test func unassignedRoomNavigationSurvivesWhenItsOnlyDevicesAreFavourites() {
        var snapshot = liveSampleSnapshot()
        snapshot.favouriteDeviceIDs.formUnion([SampleHomeData.gardenSensorUnknown.id, SampleHomeData.legacyUnsupportedDevice.id])
        let presentation = presentation(for: snapshot)

        let unassignedSection = presentation.dashboard.rooms.first { $0.key == .unassigned }
        #expect(unassignedSection != nil)
        #expect(unassignedSection?.tiles.isEmpty == true)
        #expect(unassignedSection?.countText == "In Favourites")
        #expect(presentation.sidebarRooms.first { $0.key == .unassigned }?.deviceCount == 2)
    }

    @Test func removedRoomSelectionFallsBackToWholeDashboard() {
        let key = RoomGroupKey.room(RoomID(rawValue: "sample.room.kitchen"))
        let rooms = [SidebarRoomPresentation(key: .unassigned, title: "Unassigned", deviceCount: 1)]

        #expect(ShellNavigationPresentation.sanitizedSelection(.room(key), availableRooms: rooms) == .dashboard)
        #expect(ShellNavigationPresentation.sanitizedSelection(.room(.unassigned), availableRooms: rooms) == .room(.unassigned))
        #expect(ShellNavigationPresentation.sanitizedSelection(.settings, availableRooms: rooms) == .settings)
    }

}
