import Foundation
import Testing
import HomeCore
@testable import HOMEos

/// Verifies honest read-only presentation: units, unknown states, offline and
/// stale copy, Ring delay limitations, camera media honesty, energy-key
/// aliases, pending labels and local boost-duration drafts.
struct DeviceDetailPresentationTests {
    private let updatedAt = Date(timeIntervalSince1970: 1_000_000_000)
    private var now: Date { updatedAt.addingTimeInterval(120) }
    private let formatters = DeviceDetailFormatters.test

    // MARK: Time, staleness and availability

    @Test func coarseAgeUsesOwnerApprovedCoarseBuckets() {
        #expect(DeviceDetailPresentation.coarseAge(from: updatedAt, to: updatedAt.addingTimeInterval(10)) == "just now")
        #expect(DeviceDetailPresentation.coarseAge(from: updatedAt, to: updatedAt.addingTimeInterval(50)) == "1 min ago")
        #expect(DeviceDetailPresentation.coarseAge(from: updatedAt, to: updatedAt.addingTimeInterval(120)) == "2 min ago")
        #expect(DeviceDetailPresentation.coarseAge(from: updatedAt, to: updatedAt.addingTimeInterval(3_600)) == "1 hr ago")
        #expect(DeviceDetailPresentation.coarseAge(from: updatedAt, to: updatedAt.addingTimeInterval(7_200)) == "2 hr ago")
        #expect(DeviceDetailPresentation.coarseAge(from: updatedAt, to: updatedAt.addingTimeInterval(86_400)) == "1 day ago")
    }

    @Test func futureClockSkewIsClampedToJustNow() {
        #expect(DeviceDetailPresentation.coarseAge(from: updatedAt, to: updatedAt.addingTimeInterval(-300)) == "just now")
    }

    @Test func updatedContextUsesCheckedJustNowAtRecentTimes() {
        let device = makeDeviceDetailFixture(capabilities: [], updatedAt: updatedAt)
        #expect(DeviceDetailPresentation.updatedContext(device: device, now: updatedAt.addingTimeInterval(10)) == "Checked just now")
    }

    @Test func updatedContextMarksStaleStateExplicitly() {
        let device = makeDeviceDetailFixture(capabilities: [], isStale: true, updatedAt: updatedAt)
        #expect(DeviceDetailPresentation.updatedContext(device: device, now: now) == "Last updated 2 min ago · May be stale")
    }

    @Test func offlineAvailabilityPreservesLastKnownPowerWithoutCallingItCurrent() {
        let device = makeDeviceDetailFixture(
            name: "Office Plug",
            capabilities: [.power(PowerCapability())],
            values: [.power: .bool(true)],
            connectivity: .offline,
            isReachable: false,
            updatedAt: updatedAt
        )
        let availability = DeviceDetailPresentation.availability(device: device, now: now)
        #expect(availability.level == .offline)
        #expect(availability.title == "Offline")
        #expect(availability.detail == "Office Plug is offline. Last known On, updated 2 min ago.")
        #expect(!availability.detail.contains("currently"))
        #expect(!availability.detail.contains("Currently"))
    }

    @Test func offlineDeviceWithoutPowerStateDoesNotGuessOff() {
        let device = makeDeviceDetailFixture(
            name: "Door Sensor",
            capabilities: [.contactSensor(ContactSensorCapability())],
            connectivity: .offline,
            isReachable: false,
            updatedAt: updatedAt
        )
        let availability = DeviceDetailPresentation.availability(device: device, now: now)
        #expect(availability.detail == "Door Sensor is offline. Last updated 2 min ago.")
        #expect(!availability.detail.contains("Off"))
    }

    @Test func staleAvailabilityUsesPollDerivedHonesty() {
        let device = makeDeviceDetailFixture(capabilities: [], isStale: true, updatedAt: updatedAt)
        let availability = DeviceDetailPresentation.availability(device: device, now: now)
        #expect(availability.level == .stale)
        #expect(availability.title == "May be stale")
        #expect(availability.detail == "Last updated 2 min ago · May be stale. Poll-derived state is not realtime.")
    }

    @Test func degradedAvailabilityKeepsLastKnownValuesExplicit() {
        let device = makeDeviceDetailFixture(capabilities: [], connectivity: .degraded, updatedAt: updatedAt)
        let availability = DeviceDetailPresentation.availability(device: device, now: now)
        #expect(availability.level == .degraded)
        #expect(availability.detail == "Last known values remain shown. Last updated 2 min ago.")
    }

    @Test func unknownConnectivityDoesNotClaimOnline() {
        let device = makeDeviceDetailFixture(capabilities: [], connectivity: .unknown, updatedAt: updatedAt)
        let availability = DeviceDetailPresentation.availability(device: device, now: now)
        #expect(availability.level == .unknown)
        #expect(availability.title == "Availability unknown")
    }

    @Test func onlineAvailabilityIsConcise() {
        let device = makeDeviceDetailFixture(capabilities: [], connectivity: .online, updatedAt: updatedAt)
        let availability = DeviceDetailPresentation.availability(device: device, now: now)
        #expect(availability.level == .online)
        #expect(availability.title == "Online")
        #expect(availability.detail == "Last updated 2 min ago.")
    }

    @Test func pendingCopyNeverClaimsConfirmedEndState() {
        #expect(DeviceDetailPresentation.pendingCopy(for: .setPower(true)) == "Turning on…")
        #expect(DeviceDetailPresentation.pendingCopy(for: .setPower(false)) == "Turning off…")
        #expect(DeviceDetailPresentation.pendingCopy(for: .setThermostatSetpoint(celsius: 21)) == "Changing heating target…")
        #expect(DeviceDetailPresentation.pendingCopy(for: .setSiren(true)) == "Turning on siren…")
    }

    @Test func executionPendingCopyIsScopedToTheCommandCapability() {
        let executing = DeviceDetailExecutionState(
            isExecuting: true,
            pendingCommand: .setPower(true)
        )
        #expect(executing.pendingCopy(for: .power) == "Turning on…")
        #expect(executing.pendingCopy(for: .brightness) == nil)
        #expect(DeviceDetailExecutionState.idle.pendingCopy(for: .power) == nil)

        let explicit = DeviceDetailExecutionState(
            isExecuting: true,
            pendingCommand: .setSiren(true),
            pendingCopy: "Turning on siren…"
        )
        #expect(explicit.pendingCopy(for: .siren) == "Turning on siren…")
        #expect(explicit.pendingCopy(for: .cameraLight) == nil)
    }

    @Test func detailPendingAccessibilityValueExplicitlySaysPendingAndUnconfirmed() {
        #expect(DeviceDetailPresentation.pendingAccessibilityValue == "Pending, not yet confirmed")
    }

    @Test func pendingCopyNeverUsesConfirmedEndStateLanguage() {
        for command in [
            DeviceCommand.setPower(true),
            .setPower(false),
            .setBrightness(percent: 20),
            .setThermostatSetpoint(celsius: 20),
            .setSiren(true)
        ] {
            let copy = DeviceDetailPresentation.pendingCopy(for: command)
            #expect(copy.contains("…"))
            #expect(!copy.contains(" is on"))
            #expect(!copy.contains(" is off"))
            #expect(!copy.localizedCaseInsensitiveContains("confirmed"))
        }
    }

    @Test func integrationKindFallsBackToIntegrationInstancePrefix() {
        let ring = makeDeviceDetailFixture(capabilities: [], integrationID: "ring.main")
        #expect(DeviceDetailPresentation.resolvedIntegrationKind(device: ring, explicit: nil) == .ring)
        #expect(DeviceDetailPresentation.resolvedIntegrationKind(device: ring, explicit: .hive) == .hive)
        let unknown = makeDeviceDetailFixture(capabilities: [], integrationID: "future.main")
        #expect(DeviceDetailPresentation.resolvedIntegrationKind(device: unknown, explicit: nil) == nil)
    }

    // MARK: Sensors and units

    @Test func temperatureSensorUsesCelsiusAndMissingValueIsUnavailable() {
        let device = makeDeviceDetailFixture(
            capabilities: [.temperatureSensor(TemperatureSensorCapability())],
            values: [.temperatureCelsius: .double(21.26)]
        )
        let row = DeviceDetailPresentation.temperatureRow(device: device, formatters: formatters)
        #expect(row.value == "21.3°C")

        let missing = makeDeviceDetailFixture(capabilities: [.temperatureSensor(TemperatureSensorCapability())])
        #expect(DeviceDetailPresentation.temperatureRow(device: missing, formatters: formatters).value == "Unavailable")
    }

    @Test func humiditySensorUsesPercentUnits() {
        let device = makeDeviceDetailFixture(
            capabilities: [.humiditySensor(HumiditySensorCapability())],
            values: [.humidityPercent: .double(45.6)]
        )
        #expect(DeviceDetailPresentation.humidityRow(device: device, formatters: formatters).value == "46%")
    }

    @Test func motionAndContactStatesHaveExplicitText() {
        let device = makeDeviceDetailFixture(
            capabilities: [.motionSensor(MotionSensorCapability()), .contactSensor(ContactSensorCapability())],
            values: [.motionDetected: .bool(true), .contactOpen: .bool(false)]
        )
        #expect(DeviceDetailPresentation.motionSensorRow(device: device).value == "Motion detected")
        #expect(DeviceDetailPresentation.motionSensorRow(device: device).detail == "Current state is poll-derived, not realtime.")
        #expect(DeviceDetailPresentation.contactRow(device: device).value == "Closed")

        let missing = makeDeviceDetailFixture(capabilities: [.motionSensor(MotionSensorCapability())])
        #expect(DeviceDetailPresentation.motionSensorRow(device: missing).value == "State unknown")
    }

    @Test func batteryRowsUsePercentAndExplicitLowState() {
        let device = makeDeviceDetailFixture(
            capabilities: [.battery(BatteryCapability())],
            values: [.batteryPercent: .int(84), .batteryLow: .bool(false)]
        )
        let rows = DeviceDetailPresentation.batteryRows(device: device, formatters: formatters)
        #expect(rows.count == 2)
        #expect(rows[0].value == "84%")
        #expect(rows[0].symbolName == "battery.75")
        #expect(rows[1].value == "Not low")
    }

    @Test func batteryMissingPercentIsUnavailableRatherThanZero() {
        let device = makeDeviceDetailFixture(capabilities: [.battery(BatteryCapability())])
        let rows = DeviceDetailPresentation.batteryRows(device: device, formatters: formatters)
        #expect(rows.count == 1)
        #expect(rows[0].value == "Unavailable")
        #expect(rows[0].symbolName == nil)
    }

    // MARK: Connectivity and energy

    @Test func connectivityUsesDbmForNegativeRssi() {
        let device = makeDeviceDetailFixture(
            capabilities: [.connectivity(ConnectivityCapability())],
            values: [.online: .bool(true), .signalStrength: .int(-54)],
            connectivity: .online
        )
        let rows = DeviceDetailPresentation.connectivityRows(device: device, integrationKind: .ring, formatters: formatters)
        #expect(rows[0].value == "Online")
        #expect(rows[1].value == "-54 dBm")
        #expect(rows[1].detail == nil)
    }

    @Test func hivePositiveSignalUsesPercent() {
        let device = makeDeviceDetailFixture(
            capabilities: [.connectivity(ConnectivityCapability())],
            values: [.signalStrength: .int(75)],
            connectivity: .online
        )
        let rows = DeviceDetailPresentation.connectivityRows(device: device, integrationKind: .hive, formatters: formatters)
        #expect(rows[1].value == "75%")
    }

    @Test func positiveNonHiveSignalDoesNotInventUnits() {
        let device = makeDeviceDetailFixture(
            capabilities: [.connectivity(ConnectivityCapability())],
            values: [.signalStrength: .int(75)],
            connectivity: .online
        )
        let rows = DeviceDetailPresentation.connectivityRows(device: device, integrationKind: .tapo, formatters: formatters)
        #expect(rows[1].value == "75")
        #expect(rows[1].detail == "Signal units aren’t reported by the backend for this integration.")
    }

    @Test func energyRowsUseUnitsAndAdapterAliasForCurrentPower() {
        let capability = EnergyMeteringCapability(measurementKeys: [
            "currentPowerWatts", "todayEnergyKWh", "monthEnergyKWh", "unknownMeasurement"
        ])
        let device = makeDeviceDetailFixture(
            capabilities: [.energyMetering(capability)],
            values: [
                .energyWatts: .double(12.34),
                .todayEnergyKWh: .double(1.234),
                .monthEnergyKWh: .double(45.678)
            ]
        )
        let rows = DeviceDetailPresentation.energyRows(device: device, capability: capability, formatters: formatters)
        #expect(rows.map(\.id) == ["energy.current", "energy.today", "energy.month"])
        #expect(rows[0].value == "12.3 W")
        #expect(rows[1].value == "1.23 kWh")
        #expect(rows[2].value == "45.68 kWh")
    }

    @Test func documentedEnergyWattsMeasurementKeyIsAlsoSupported() {
        let capability = EnergyMeteringCapability(measurementKeys: ["energyWatts"])
        let device = makeDeviceDetailFixture(
            capabilities: [.energyMetering(capability)],
            values: [.energyWatts: .double(3)]
        )
        let rows = DeviceDetailPresentation.energyRows(device: device, capability: capability, formatters: formatters)
        #expect(rows.count == 1)
        #expect(rows[0].value == "3.0 W")
    }

    @Test func unknownEnergyMeasurementKeysAreHonestlyOmitted() {
        let capability = EnergyMeteringCapability(measurementKeys: ["voltageRaw"])
        let device = makeDeviceDetailFixture(capabilities: [.energyMetering(capability)])
        let rows = DeviceDetailPresentation.energyRows(device: device, capability: capability, formatters: formatters)
        #expect(rows.count == 1)
        #expect(rows[0].value == "No energy measurements reported")
    }

    // MARK: Camera and event honesty

    @Test func ringCameraNeverImpliesLiveView() {
        let capability = CameraCapability(supportsSnapshot: true, supportsLiveStream: false, supportsRecordingHistory: true)
        let device = makeDeviceDetailFixture(
            capabilities: [.camera(capability)],
            integrationID: "ring.main"
        )
        let rows = DeviceDetailPresentation.cameraRows(device: device, capability: capability)
        #expect(rows[0].title == "Live view")
        #expect(rows[0].value == "Unavailable")
        #expect(rows[0].detail == "Live view isn’t available in HOMEos. It is being assessed separately.")
        #expect(rows[1].value == "Available on demand")
        #expect(rows[2].value == "Depends on event/access")
    }

    @Test func ringCameraOffersLiveViewOnlyWhenTheFeatureIsOnAndNotInSampleMode() {
        let capability = CameraCapability(supportsSnapshot: true, supportsLiveStream: false, supportsRecordingHistory: true)
        let device = makeDeviceDetailFixture(capabilities: [.camera(capability)], integrationID: "ring.main")
        let rows = DeviceDetailPresentation.cameraRows(device: device, capability: capability, ringLiveViewEnabled: true)
        #expect(rows[0].value == "On request")
        #expect(rows[0].detail == "Start live view above. It uses Ring’s own connection, one camera at a time, only while HOMEos is open.")
        var disabled = device
        disabled.metadata["ring.liveViewDisabled"] = "true"
        #expect(DeviceDetailPresentation.cameraRows(device: disabled, capability: capability, ringLiveViewEnabled: true)[0].value == "Unavailable")
        var sample = device
        sample.metadata["homeos.sample"] = "true"
        #expect(DeviceDetailPresentation.cameraRows(device: sample, capability: capability, ringLiveViewEnabled: true)[0].value == "Unavailable")
    }

    @Test func reportedLiveStreamCapabilityIsNotMisrepresentedAsWiredMedia() {
        let capability = CameraCapability(supportsSnapshot: false, supportsLiveStream: true, supportsRecordingHistory: false)
        let device = makeDeviceDetailFixture(capabilities: [.camera(capability)])
        let rows = DeviceDetailPresentation.cameraRows(device: device, capability: capability)
        #expect(rows[0].value == "Unavailable here")
        #expect(rows[0].detail == "The integration reports live-stream capability, but no live-view surface is attached here.")
    }

    @Test func explicitRingIntegrationKindControlsCameraCopyWhenInstanceIDIsOpaque() {
        let capability = CameraCapability(supportsSnapshot: false, supportsLiveStream: false, supportsRecordingHistory: false)
        let device = makeDeviceDetailFixture(capabilities: [.camera(capability)], integrationID: "opaque.instance")
        let rows = DeviceDetailPresentation.cameraRows(device: device, capability: capability, integrationKind: .ring)
        #expect(rows[0].detail == "Live view isn’t available in HOMEos. It is being assessed separately.")
    }

    @Test func unsupportedSnapshotAndRecordingAreExplicit() {
        let capability = CameraCapability(supportsSnapshot: false, supportsLiveStream: false, supportsRecordingHistory: false)
        let device = makeDeviceDetailFixture(capabilities: [.camera(capability)])
        let rows = DeviceDetailPresentation.cameraRows(device: device, capability: capability)
        #expect(rows[1].value == "Unavailable")
        #expect(rows[1].detail == "Snapshot isn’t available for this camera.")
        #expect(rows[2].value == "Unavailable")
        #expect(rows[2].detail == "Recording isn’t available for this camera.")
    }

    @Test func ringMetadataExplainsLiveViewDisabledWithoutOfferingControl() {
        let capability = CameraCapability(supportsSnapshot: true, supportsLiveStream: false, supportsRecordingHistory: false)
        let device = makeDeviceDetailFixture(
            capabilities: [.camera(capability)],
            integrationID: "ring.main",
            metadata: ["ring.liveViewDisabled": "true"]
        )
        let rows = DeviceDetailPresentation.cameraRows(device: device, capability: capability)
        #expect(rows[0].detail == "Ring reports live view is disabled for this camera. Live view isn’t available in HOMEos.")
    }

    @Test func inactiveRingSubscriptionIsNamedInRecordingCapabilityCopy() {
        let capability = CameraCapability(supportsSnapshot: true, supportsLiveStream: false, supportsRecordingHistory: false)
        let device = makeDeviceDetailFixture(
            capabilities: [.camera(capability)],
            integrationID: "ring.main",
            metadata: ["ring.recordingSubscriptionInactive": "true"]
        )
        let rows = DeviceDetailPresentation.cameraRows(device: device, capability: capability)
        #expect(rows[2].detail == "Recording isn’t available for this camera. Ring reports no active recording subscription.")
    }

    @Test func ringEncryptionMetadataIsExplainedWithoutClaimingEveryRecordingIsMissing() {
        let capability = CameraCapability(supportsSnapshot: true, supportsLiveStream: false, supportsRecordingHistory: true)
        let device = makeDeviceDetailFixture(
            capabilities: [.camera(capability)],
            integrationID: "ring.main",
            metadata: ["ring.videoEndToEndEncryption": "true"]
        )
        let rows = DeviceDetailPresentation.cameraRows(device: device, capability: capability, integrationKind: .ring)
        #expect(rows[2].detail?.contains("Ring reports video end-to-end encryption") == true)
        #expect(rows[2].detail?.contains("Encrypted recordings can’t be played in HOMEos") == true)
        #expect(rows[2].detail?.contains("older unencrypted recordings may remain available") == true)
    }

    @Test func sampleRingCameraDoesNotClaimMediaIsFetched() {
        let capability = CameraCapability(supportsSnapshot: true, supportsLiveStream: false, supportsRecordingHistory: true)
        let device = makeDeviceDetailFixture(
            capabilities: [.camera(capability)],
            integrationID: "sample.ring",
            metadata: ["homeos.sample": "true"]
        )
        let rows = DeviceDetailPresentation.cameraRows(device: device, capability: capability, integrationKind: .ring)
        #expect(rows[1].value == "Not fetched in sample")
        #expect(rows[1].detail == "Sample mode does not fetch snapshots; no fake snapshot is shown.")
        #expect(rows[2].value == "Not fetched in sample")
        #expect(rows[2].detail == "Sample mode does not fetch recordings; no fake recording is shown.")
    }

    @Test func ringEventUsesAgeAndDelayContext() {
        let eventDate = now.addingTimeInterval(-120)
        let event = DeviceDetailEvent(id: "event-1", kind: .motion, occurredAt: eventDate, summary: "Motion detected")
        let rows = DeviceDetailPresentation.eventRows(
            kind: .motion,
            capability: EventCapability(expiresAfterSeconds: 180),
            events: [event],
            integrationKind: .ring,
            now: now
        )
        #expect(rows.count == 1)
        #expect(rows[0].title == "Latest motion")
        #expect(rows[0].value == "Detected about 2 min ago")
        #expect(rows[0].detail == "Motion detected. Ring history can be delayed.")
    }

    @Test func missingRingEventDoesNotClaimRealtimeMonitoring() {
        let rows = DeviceDetailPresentation.eventRows(
            kind: .ding,
            capability: EventCapability(expiresAfterSeconds: 180),
            events: [],
            integrationKind: .ring,
            now: now
        )
        #expect(rows[0].title == "Latest doorbell ding")
        #expect(rows[0].value == "No recent doorbell events")
        #expect(rows[0].detail == "Ring history can be delayed.")
    }

    @Test func eventRowsSelectLatestMatchingKindOnly() {
        let old = DeviceDetailEvent(id: "old", kind: .motion, occurredAt: now.addingTimeInterval(-600), summary: nil)
        let latest = DeviceDetailEvent(id: "latest", kind: .motion, occurredAt: now.addingTimeInterval(-60), summary: nil)
        let ding = DeviceDetailEvent(id: "ding", kind: .ding, occurredAt: now.addingTimeInterval(-30), summary: nil)
        let rows = DeviceDetailPresentation.eventRows(
            kind: .motion,
            capability: EventCapability(),
            events: [old, ding, latest],
            integrationKind: .tapo,
            now: now
        )
        #expect(rows[0].value == "Detected about 1 min ago")
    }

    @Test func nonRingEventExpiryUsesExactUnits() {
        let rows = DeviceDetailPresentation.eventRows(
            kind: .motion,
            capability: EventCapability(expiresAfterSeconds: 90),
            events: [],
            integrationKind: .tapo,
            now: now
        )
        #expect(rows[0].detail == "Event activation expires after 90 sec.")
    }

    // MARK: Colour state honesty

    @Test func reportedHSVStateRequiresBothBackendValues() {
        let complete = makeDeviceDetailFixture(
            capabilities: [.colorHSV(ColorHSVCapability())],
            values: [.hueDegrees: .int(120), .saturationPercent: .int(80)]
        )
        #expect(DeviceDetailPresentation.reportedHSVState(device: complete)?.hueDegrees == 120)
        #expect(DeviceDetailPresentation.reportedHSVState(device: complete)?.saturationPercent == 80)

        let hueOnly = makeDeviceDetailFixture(
            capabilities: [.colorHSV(ColorHSVCapability())],
            values: [.hueDegrees: .int(120)]
        )
        #expect(DeviceDetailPresentation.reportedHSVState(device: hueOnly) == nil)
        let missing = makeDeviceDetailFixture(capabilities: [.colorHSV(ColorHSVCapability())])
        #expect(DeviceDetailPresentation.reportedHSVState(device: missing) == nil)
    }

    // MARK: Boost draft

    @Test func boostDurationDraftClampsInitialValueToPositiveMinimum() {
        let draft = BoostDurationDraft(minutes: 0)
        #expect(draft.minutes == 1)
    }

    @Test func boostDurationDraftUsesFifteenMinuteExplicitSteps() {
        var draft = BoostDurationDraft(minutes: 30, maximumMinutes: 120)
        draft.increment()
        #expect(draft.minutes == 45)
        draft.decrement()
        draft.decrement()
        #expect(draft.minutes == 15)
    }

    @Test func boostDurationDraftRespectsBackendMaximumWhenPresent() {
        var draft = BoostDurationDraft(minutes: 110, maximumMinutes: 120)
        draft.increment()
        #expect(draft.minutes == 120)
        draft.increment()
        #expect(draft.minutes == 120)
    }

    @Test func boostDurationDraftDoesNotInventMaximumWhenBackendOmitsIt() {
        var draft = BoostDurationDraft(minutes: 350, maximumMinutes: nil)
        draft.increment()
        #expect(draft.minutes == 365)
        for _ in 0..<30 { draft.decrement() }
        #expect(draft.minutes == 1)
    }
}
