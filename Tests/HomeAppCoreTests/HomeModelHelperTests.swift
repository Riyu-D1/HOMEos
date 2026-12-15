import Foundation
import HomeCore
import Testing
@testable import HomeAppCore

@MainActor
struct HomeModelHelperTests {
    @Test func powerPresentationNeverTreatsOfflineStaleOrUnknownLastKnownOnAsCurrentlyOn() {
        let confirmedOn = DevicePowerPresenter.presentation(for: makePowerDevice(nativeID: "on", power: true))
        #expect(confirmedOn.status == .on)
        #expect(confirmedOn.visualEmphasis == .active)
        #expect(confirmedOn.confirmedPower == true)
        #expect(confirmedOn.isConfirmedCurrentlyOn)

        let confirmedOff = DevicePowerPresenter.presentation(for: makePowerDevice(nativeID: "off", power: false))
        #expect(confirmedOff.status == .off)
        #expect(confirmedOff.visualEmphasis == .neutral)
        #expect(confirmedOff.confirmedPower == false)
        #expect(!confirmedOff.isConfirmedCurrentlyOn)

        let offline = DevicePowerPresenter.presentation(
            for: makePowerDevice(nativeID: "offline", power: true, connectivity: .offline, isReachable: false, isStale: true)
        )
        #expect(offline.status == .offline)
        #expect(offline.visualEmphasis == .neutral)
        #expect(offline.lastKnownPower == true)
        #expect(offline.confirmedPower == nil)
        #expect(!offline.isConfirmedCurrentlyOn)

        let authenticationBlocked = DevicePowerPresenter.presentation(
            for: makePowerDevice(nativeID: "auth-blocked", power: true),
            adapterHealth: AdapterHealth(state: .needsAuthentication)
        )
        #expect(authenticationBlocked.status == .offline)
        #expect(authenticationBlocked.visualEmphasis == .neutral)
        #expect(authenticationBlocked.lastKnownPower == true)
        #expect(authenticationBlocked.confirmedPower == nil)

        let stale = DevicePowerPresenter.presentation(
            for: makePowerDevice(nativeID: "stale", power: true, connectivity: .online, isReachable: true, isStale: true)
        )
        #expect(stale.status == .stale)
        #expect(stale.visualEmphasis == .neutral)
        #expect(stale.lastKnownPower == true)
        #expect(stale.confirmedPower == nil)
        #expect(!stale.isConfirmedCurrentlyOn)

        let unknownConnectivity = DevicePowerPresenter.presentation(
            for: makePowerDevice(nativeID: "unknown-connectivity", power: true, connectivity: .unknown)
        )
        #expect(unknownConnectivity.status == .unknown)
        #expect(unknownConnectivity.visualEmphasis == .neutral)
        #expect(unknownConnectivity.lastKnownPower == true)
        #expect(unknownConnectivity.confirmedPower == nil)
        #expect(!unknownConnectivity.isConfirmedCurrentlyOn)

        var missingPowerState = makePowerDevice(nativeID: "missing-power-state", power: true)
        missingPowerState.state.values.removeValue(forKey: .power)
        let unknownValue = DevicePowerPresenter.presentation(for: missingPowerState)
        #expect(unknownValue.status == .unknown)
        #expect(unknownValue.visualEmphasis == .neutral)
        #expect(unknownValue.confirmedPower == nil)

        let pendingCommand = PendingCommand(
            key: PendingCommandKey(deviceID: missingPowerState.id, control: .power),
            command: .setPower(true),
            startedAt: Date(),
            timeoutAt: Date().addingTimeInterval(1)
        )
        let pending = DevicePowerPresenter.presentation(
            for: makePowerDevice(nativeID: "pending", power: false),
            pendingCommand: pendingCommand
        )
        #expect(pending.status == .pending)
        #expect(pending.visualEmphasis == .pendingOn)
        #expect(pending.requestedPower == true)
        #expect(pending.confirmedPower == false)
        #expect(!pending.isConfirmedCurrentlyOn)
    }

    @Test func roomGroupingIsStableIncludesEmptyRoomsAndAppendsUnassignedDevices() {
        let emptyRoom = Room(
            id: "sample.room.empty",
            homeID: SampleHomeData.home.id,
            name: "Empty",
            sortOrder: 5
        )
        let rooms = SampleHomeData.rooms + [emptyRoom]
        let groups = HomeModelOrganization.roomGroups(devices: SampleHomeData.devices, rooms: rooms)

        #expect(groups.count == rooms.count + 1)
        #expect(Array(groups.map(\.key).prefix(rooms.count)) == rooms.map { RoomGroupKey.room($0.id) })
        #expect(groups.last?.key == .unassigned)

        let emptyGroup = groups.first { $0.key == .room(emptyRoom.id) }
        #expect(emptyGroup?.devices.isEmpty == true)

        let officeGroup = groups.first { $0.key == .room(RoomID(rawValue: "sample.room.office")) }
        #expect(officeGroup?.devices.map(\.name) == ["Office Plug", "Washing Machine Plug"])

        let unassignedIDs = groups.last?.devices.map(\.id) ?? []
        #expect(unassignedIDs.contains(SampleHomeData.gardenSensorUnknown.id))
        #expect(unassignedIDs.contains(SampleHomeData.legacyUnsupportedDevice.id))

        let favourites = HomeModelOrganization.favouriteDevices(
            devices: SampleHomeData.devices,
            favouriteDeviceIDs: [SampleHomeData.kitchenLampOn.id, DeviceID(rawValue: "deleted.device")]
        )
        #expect(favourites.map(\.id) == [SampleHomeData.kitchenLampOn.id])
    }

    @Test func favouritesPersistSortedRawIDsAndTolerateDeletedDevices() async throws {
        let first = makePowerDevice(nativeID: "favourite-a", power: false)
        let second = makePowerDevice(nativeID: "favourite-b", power: true)
        let environment = try await makeSeededController(
            devices: [first, second],
            integrationInstance: makeFakeIntegrationInstance()
        )
        let testDefaults = makeTestUserDefaults()
        defer { cleanupTestUserDefaults(testDefaults.defaults, suiteName: testDefaults.suiteName) }
        let persistence = UserDefaultsDeviceFavouritesStore(userDefaults: testDefaults.defaults)
        let store = HomeStore(
            controller: environment.controller,
            favouritesPersistence: persistence,
            invalidationCoalescingInterval: 0.03
        )
        defer { store.stop() }
        await store.start()

        #expect(store.toggleFavourite(first.id))
        #expect(store.toggleFavourite(second.id))
        #expect(store.isFavourite(first.id))
        #expect(store.favouriteDevices().map(\.id) == [first.id, second.id])

        let expectedRawValues = [first.id.rawValue, second.id.rawValue].sorted()
        #expect(testDefaults.defaults.stringArray(forKey: UserDefaultsDeviceFavouritesStore.defaultKey) == expectedRawValues)

        let reloadedStore = HomeStore(controller: environment.controller, favouritesPersistence: persistence)
        #expect(reloadedStore.favouriteDeviceIDs == [first.id, second.id])

        try await environment.controller.removeIntegration(id: environment.adapter.integrationID, signOutFirst: false)
        let removed = await waitUntil(timeout: 1.0) {
            store.devices.isEmpty
        }
        #expect(removed)
        #expect(store.favouriteDevices().isEmpty)
        #expect(store.isFavourite(first.id))

        // Removing a stale favourite is allowed even though the device no longer exists.
        #expect(!store.toggleFavourite(first.id))
        #expect(!store.isFavourite(first.id))
        #expect(testDefaults.defaults.stringArray(forKey: UserDefaultsDeviceFavouritesStore.defaultKey) == [second.id.rawValue])
    }

    @Test func sampleDataCoversRequiredCasesTruthfullyWithoutInventingCapabilities() throws {
        #expect(SampleHomeData.kitchenLampOn.supports(.power))
        #expect(SampleHomeData.kitchenLampOn.state[.power]?.boolValue == true)
        #expect(SampleHomeData.bedroomLampOff.supports(.power))
        #expect(SampleHomeData.bedroomLampOff.state[.power]?.boolValue == false)

        #expect(SampleHomeData.hallThermostat.supports(.thermostat))
        #expect(SampleHomeData.hallThermostat.state[.targetTemperatureCelsius]?.doubleValue != nil)
        #expect(SampleHomeData.hallThermostat.state[.heatingAction]?.stringValue == HeatingAction.heating.rawValue)

        #expect(SampleHomeData.officePlugOffline.connectivity == .offline)
        #expect(SampleHomeData.officePlugOffline.state.isReachable == false)
        #expect(SampleHomeData.officePlugOffline.state.isStale)
        #expect(SampleHomeData.officePlugOffline.state[.power]?.boolValue == true)
        let offlinePresentation = DevicePowerPresenter.presentation(for: SampleHomeData.officePlugOffline)
        #expect(offlinePresentation.status == .offline)
        #expect(offlinePresentation.visualEmphasis == .neutral)

        #expect(SampleHomeData.porchLightStale.state.isStale)
        #expect(DevicePowerPresenter.presentation(for: SampleHomeData.porchLightStale).status == .stale)

        #expect(SampleHomeData.frontDoorbell.supports(.camera))
        let cameraCapability = try #require(SampleHomeData.frontDoorbell.capability(.camera))
        guard case .camera(let camera) = cameraCapability else {
            Issue.record("Expected doorbell camera capability")
            return
        }
        #expect(camera.supportsSnapshot)
        #expect(!camera.supportsLiveStream)
        #expect(camera.supportsRecordingHistory)
        #expect(SampleHomeData.frontDoorbell.supports(.motionEvents))
        #expect(SampleHomeData.frontDoorbell.supports(.dingEvents))

        #expect(SampleHomeData.washingMachinePlug.supports(.energyMetering))
        #expect(SampleHomeData.washingMachinePlug.state[.energyWatts]?.doubleValue != nil)
        #expect(SampleHomeData.washingMachinePlug.state[.todayEnergyKWh]?.doubleValue != nil)

        #expect(SampleHomeData.gardenSensorUnknown.supports(.temperatureSensor))
        #expect(SampleHomeData.gardenSensorUnknown.state[.temperatureCelsius] == nil)
        #expect(SampleHomeData.legacyUnsupportedDevice.capabilities.isEmpty)

        // Sample automation snapshots exist exactly for sample devices that
        // report automation capabilities — never invented for the others.
        let automationKinds: Set<CapabilityKind> = [.deviceSchedule, .countdownTimer, .awayMode]
        for device in SampleHomeData.devices {
            let hasAutomationCapability = device.capabilities.contains { automationKinds.contains($0.kind) }
            #expect((SampleAutomationData.snapshot(for: device.id) != nil) == hasAutomationCapability)
        }
        let lampSnapshot = SampleAutomationData.snapshot(for: SampleHomeData.kitchenLampOn.id)
        #expect(lampSnapshot?.schedule?.rules.isEmpty == false)
        #expect(lampSnapshot?.awayMode?.rules.isEmpty == false)

        for device in SampleHomeData.devices {
            #expect(device.metadata["homeos.sample"] == "true")
            if device.state[.power] != nil {
                #expect(device.supports(.power))
            }
            if device.state[.energyWatts] != nil || device.state[.todayEnergyKWh] != nil || device.state[.monthEnergyKWh] != nil {
                #expect(device.supports(.energyMetering))
            }
            if case .camera(let sampleCamera)? = device.capability(.camera) {
                #expect(!sampleCamera.supportsLiveStream)
            }
        }
    }
}
