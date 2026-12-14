import Foundation
import HomeAppCore
import HomeCore
import Testing
@testable import HOMEos

/// Verifies truthful, capability-driven tile presentation over deterministic
/// `SampleHomeData`: no invented controls, neutral offline/stale/unknown
/// treatment, explicit pending semantics and non-leaking actionable errors.
struct DeviceTilePresentationTests {
    private let locale = Locale(identifier: "en_US")

    private var sampleShortTime: String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter.string(from: SampleHomeData.referenceDate)
    }

    private func tile(
        for device: Device,
        roomName: String? = nil,
        pendingCommand: PendingCommand? = nil,
        adapterHealth: AdapterHealth? = nil,
        integrationDisplayName: String? = nil,
        commandError: CommandErrorState? = nil,
        showsRoomName: Bool = false
    ) -> DeviceTilePresentation {
        DeviceTilePresenter.presentation(
            for: device,
            roomName: roomName,
            pendingCommand: pendingCommand,
            adapterHealth: adapterHealth,
            integrationDisplayName: integrationDisplayName,
            commandError: commandError,
            showsRoomName: showsRoomName,
            locale: locale,
            now: SampleHomeData.referenceDate
        )
    }

    // MARK: Writable power quick action

    @Test func confirmedOnWritablePowerTileOffersInverseQuickAction() {
        let tile = tile(for: SampleHomeData.kitchenLampOn)

        #expect(tile.powerPresentation.status == .on)
        #expect(tile.visualState == .on)
        #expect(tile.hasWritablePower)
        #expect(tile.quickPowerTarget == false)
        #expect(tile.isQuickPowerEnabled)
        #expect(!tile.bodyOpensDetail)
        #expect(tile.isBodyActionEnabled)
        #expect(tile.stateText == "On · 68%")
        #expect(tile.symbolName == "lightbulb.fill")
        #expect(tile.accessibility.bodyLabel == "Kitchen Lamp, power button")
        #expect(tile.accessibility.bodyValue == "On · 68%")
        #expect(tile.accessibility.bodyHint == "Turns Kitchen Lamp off.")
        #expect(tile.accessibility.detailLabel == "Open Kitchen Lamp controls")
    }

    @Test func confirmedOffWritablePowerTileOffersTurnOnAction() {
        let tile = tile(for: SampleHomeData.bedroomLampOff)

        #expect(tile.powerPresentation.status == .off)
        #expect(tile.visualState == .off)
        #expect(tile.quickPowerTarget == true)
        #expect(tile.isQuickPowerEnabled)
        #expect(tile.accessibility.bodyHint == "Turns Bedroom Lamp on.")
    }

    @Test func favouriteTileCanIncludeRoomContextInPowerAccessibilityLabel() {
        let tile = tile(
            for: SampleHomeData.kitchenLampOn,
            roomName: "Kitchen",
            showsRoomName: true
        )
        #expect(tile.accessibility.bodyLabel == "Kitchen Lamp in Kitchen, power button")
        #expect(tile.accessibility.detailLabel == "Open Kitchen Lamp controls")
    }

    // MARK: Neutral offline/stale/unknown truthfulness

    @Test func offlineLastKnownOnIsNeutralCopyAndDoesNotOfferToggle() {
        let tile = tile(for: SampleHomeData.officePlugOffline)

        #expect(tile.powerPresentation.status == .offline)
        #expect(!tile.powerPresentation.isConfirmedCurrentlyOn)
        #expect(tile.visualState == .off)
        #expect(tile.stateText == "Offline · Last known on, updated \(sampleShortTime)")
        #expect(tile.quickPowerTarget == nil)
        #expect(!tile.isQuickPowerEnabled)
        #expect(!tile.bodyOpensDetail)
        #expect(!tile.isBodyActionEnabled)
        #expect(tile.accessibility.bodyValue == "Offline · Last known on, updated \(sampleShortTime)")
    }

    @Test func staleLastKnownOnIsNeutralAndDoesNotOfferToggle() {
        let tile = tile(for: SampleHomeData.porchLightStale)

        #expect(tile.powerPresentation.status == .stale)
        #expect(tile.visualState == .off)
        #expect(tile.stateText == "May be stale · On as of \(sampleShortTime)")
        #expect(tile.quickPowerTarget == nil)
        #expect(!tile.isQuickPowerEnabled)
    }

    @Test func staleSnapshotFromPreviousDayIncludesDateInTimestamp() {
        var device = SampleHomeData.porchLightStale
        device.state.updatedAt = SampleHomeData.referenceDate.addingTimeInterval(-86_400)
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        let expectedTimestamp = formatter.string(from: device.state.updatedAt)
        let tile = tile(for: device)

        #expect(tile.stateText == "May be stale · On as of \(expectedTimestamp)")
    }

    @Test func authenticationBlockedIntegrationIsNeutralEvenWhenLastKnownOn() {
        let tile = tile(
            for: SampleHomeData.kitchenLampOn,
            adapterHealth: AdapterHealth(state: .needsAuthentication),
            integrationDisplayName: "Hive"
        )

        #expect(tile.powerPresentation.status == .offline)
        #expect(tile.visualState == .off)
        #expect(tile.stateText == "Sign in required for Hive · Last known on, updated \(sampleShortTime)")
        #expect(tile.quickPowerTarget == nil)
    }

    @Test func blankIntegrationDisplayNameFallsBackToGenericBlockingCopy() {
        let tile = tile(
            for: SampleHomeData.kitchenLampOn,
            adapterHealth: AdapterHealth(state: .needsAuthentication),
            integrationDisplayName: "   "
        )

        #expect(tile.stateText.hasPrefix("Sign in required · Last known on, updated ") == true)
    }

    // MARK: Pending presentation

    @Test func pendingPowerUsesUnconfirmedVisualCopyAndPreventsDuplicateToggle() {
        let device = SampleHomeData.bedroomLampOff
        let pending = PendingCommand(
            key: PendingCommandKey(deviceID: device.id, control: .power),
            command: .setPower(true),
            startedAt: SampleHomeData.referenceDate,
            timeoutAt: SampleHomeData.referenceDate.addingTimeInterval(10)
        )
        let tile = tile(for: device, pendingCommand: pending)

        #expect(tile.powerPresentation.status == .pending)
        #expect(tile.visualState == .pending(requestedActive: true))
        #expect(tile.isPending)
        #expect(tile.quickPowerTarget == nil)
        #expect(!tile.isQuickPowerEnabled)
        #expect(!tile.isBodyActionEnabled)
        #expect(tile.accessibility.bodyValue == "Turning on, not yet confirmed")
        #expect(tile.accessibility.bodyValue != "On")
        #expect(!tile.accessibility.bodyValue.contains("confirmed on"))
    }

    // MARK: Failure copy

    @Test func commandFailureUsesActionableCopyWithoutRawErrorDetails() {
        let device = SampleHomeData.bedroomLampOff
        let key = PendingCommandKey(deviceID: device.id, control: .power)
        let error = CommandErrorState(
            key: key,
            command: .setPower(true),
            kind: .failed,
            action: .tryAgain,
            detail: "raw adapter token secret must not be shown"
        )
        let tile = tile(for: device, commandError: error)

        #expect(tile.errorText == "Couldn’t turn on. Try again.")
        #expect(tile.errorText?.contains("token") == false)
        #expect(tile.errorText?.contains("secret") == false)
        #expect(tile.accessibility.bodyValue.contains("Couldn’t turn on. Try again."))
    }

    // MARK: Non-power capability honesty

    @Test func thermostatTileIsReadOnlyDetailWithoutInventedPowerControl() {
        let tile = tile(for: SampleHomeData.hallThermostat)

        #expect(!tile.hasWritablePower)
        #expect(tile.bodyOpensDetail)
        #expect(tile.isBodyActionEnabled)
        #expect(tile.quickPowerTarget == nil)
        #expect(tile.stateText == "19.5°C · Heating to 21.0°C")
        #expect(tile.symbolName == "thermometer.sun.fill")
        #expect(tile.accessibility.bodyLabel == "Open Hall Thermostat details")
        #expect(tile.accessibility.detailLabel == "Open Hall Thermostat details")
    }

    @Test func doorbellTileDoesNotInventLiveViewOrPowerControls() {
        let tile = tile(for: SampleHomeData.frontDoorbell)

        #expect(!tile.hasWritablePower)
        #expect(tile.bodyOpensDetail)
        #expect(tile.quickPowerTarget == nil)
        #expect(tile.stateText == "Battery 84%")
        #expect(tile.symbolName == "camera")
        let copy = "\(tile.stateText) \(tile.accessibility.bodyValue) \(tile.accessibility.detailLabel)".lowercased()
        #expect(!copy.contains("live"))
        #expect(!copy.contains("stream"))
        #expect(!copy.contains("video"))
    }

    @Test func unknownSensorAndUnsupportedDeviceDoNotGainControls() {
        let sensor = tile(for: SampleHomeData.gardenSensorUnknown)
        #expect(sensor.stateText == "State unknown")
        #expect(sensor.quickPowerTarget == nil)
        #expect(sensor.bodyOpensDetail)
        #expect(sensor.symbolName == "thermometer.sun")

        var onlineUnsupported = SampleHomeData.legacyUnsupportedDevice
        onlineUnsupported.connectivity = .online
        let unsupported = tile(for: onlineUnsupported)
        #expect(unsupported.stateText == "No supported controls")
        #expect(unsupported.quickPowerTarget == nil)
        #expect(unsupported.bodyOpensDetail)
        #expect(unsupported.symbolName == "questionmark.circle.fill")
    }

    @Test func unknownConnectivityPreservesCachedReadingAsLastReportedRatherThanCurrent() {
        var sensor = SampleHomeData.gardenSensorUnknown
        sensor.state[.temperatureCelsius] = .double(20.5)
        let tile = tile(for: sensor)

        #expect(tile.stateText == "Connection unknown · Last reported 20.5°C, updated \(sampleShortTime)")
        #expect(tile.visualState == .off)
        #expect(!tile.stateText.hasPrefix("20.5°C"))
    }

    @Test func readOnlyPowerStateIsShownButDoesNotBecomeAControl() {
        var readOnlyOn = SampleHomeData.bedroomLampOff
        readOnlyOn.capabilities = [.power(PowerCapability(isWritable: false))]
        readOnlyOn.state[.power] = .bool(true)
        let tile = tile(for: readOnlyOn)

        #expect(tile.powerPresentation.status == .unsupported)
        #expect(tile.visualState == .off)
        #expect(!tile.hasWritablePower)
        #expect(tile.bodyOpensDetail)
        #expect(tile.quickPowerTarget == nil)
        // The state value itself is still truthful evidence; only the control
        // is absent because power is not writable.
        #expect(tile.stateText == "On · 35%")
    }
}
