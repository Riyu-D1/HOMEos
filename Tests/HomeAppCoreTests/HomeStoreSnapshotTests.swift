import Foundation
import HomeCore
import Testing
@testable import HomeAppCore

@MainActor
struct HomeStoreSnapshotTests {
    @Test func initialSnapshotSeedingReadsAuthoritativeControllerState() async throws {
        let device = makePowerDevice(nativeID: "seeded-lamp", power: true)
        let environment = try await makeSeededController(
            devices: [device],
            integrationInstance: makeFakeIntegrationInstance()
        )
        let room = try await environment.controller.createRoom(name: "Kitchen", sortOrder: 2)
        try await environment.controller.assignDevice(device.id, to: room.id)

        let testDefaults = makeTestUserDefaults()
        defer { cleanupTestUserDefaults(testDefaults.defaults, suiteName: testDefaults.suiteName) }
        let store = HomeStore(
            controller: environment.controller,
            favouritesPersistence: UserDefaultsDeviceFavouritesStore(userDefaults: testDefaults.defaults),
            invalidationCoalescingInterval: 0.03
        )
        defer { store.stop() }

        await store.start()

        #expect(store.homes.count == 1)
        #expect(store.rooms.map(\.id) == [room.id])
        #expect(store.devices.map(\.id) == [device.id])
        #expect(store.devices.first?.roomID == room.id)
        #expect(store.devices.first?.state[.power]?.boolValue == true)
        #expect(store.integrations.map(\.id) == [IntegrationID(rawValue: "fake")])
        #expect(store.adapterHealth[environment.adapter.integrationID]?.state == .ready)
        #expect(store.loadingState.isBusy == false)
        #expect(store.recentActivity.contains { $0.kind == .roomAdded })
        #expect(store.snapshotRefreshCount == 1)
    }

    @Test func subscriptionCapturesMutationInSubscribeSeedWindow() async throws {
        let device = makePowerDevice(nativeID: "window-lamp", power: false)
        let environment = try await makeSeededController(devices: [device])
        let testDefaults = makeTestUserDefaults()
        defer { cleanupTestUserDefaults(testDefaults.defaults, suiteName: testDefaults.suiteName) }
        let store = HomeStore(
            controller: environment.controller,
            favouritesPersistence: UserDefaultsDeviceFavouritesStore(userDefaults: testDefaults.defaults),
            invalidationCoalescingInterval: 0.15
        )
        defer { store.stop() }

        store.beforeInitialSnapshotReadForTesting = {
            await environment.adapter.publishPower(true, deviceID: device.id)
            let controllerUpdated = await waitUntil(timeout: 0.5) {
                await environment.controller.device(id: device.id)?.state[.power]?.boolValue == true
            }
            #expect(controllerUpdated)
        }

        await store.start()

        // The explicit seed sees the authoritative mutation, and the live-only event
        // buffered by the pre-seed subscription still produces one coalesced refresh.
        #expect(store.devices.first?.state[.power]?.boolValue == true)
        #expect(store.snapshotRefreshCount == 1)
        let followUpRefresh = await waitUntil(timeout: 0.7) {
            store.snapshotRefreshCount >= 2
        }
        #expect(followUpRefresh)
        #expect(store.devices.first?.state[.power]?.boolValue == true)
    }

    @Test func eventInvalidationsRefreshSnapshotsAndCoalesceBursts() async throws {
        let device = makePowerDevice(nativeID: "burst-lamp", power: false)
        let environment = try await makeSeededController(devices: [device])
        let testDefaults = makeTestUserDefaults()
        defer { cleanupTestUserDefaults(testDefaults.defaults, suiteName: testDefaults.suiteName) }
        let store = HomeStore(
            controller: environment.controller,
            favouritesPersistence: UserDefaultsDeviceFavouritesStore(userDefaults: testDefaults.defaults),
            invalidationCoalescingInterval: 0.15
        )
        defer { store.stop() }
        await store.start()
        let initialRefreshCount = store.snapshotRefreshCount

        for value in [true, false, true, false, true] {
            await environment.adapter.publishPower(value, deviceID: device.id)
        }

        let finalStateArrived = await waitUntil(timeout: 1.0) {
            store.devices.first?.state[.power]?.boolValue == true
        }
        #expect(finalStateArrived)

        let countAfterQuietPeriod = store.snapshotRefreshCount
        try await Task.sleep(nanoseconds: 250_000_000)
        #expect(store.snapshotRefreshCount == countAfterQuietPeriod)
        #expect(store.snapshotRefreshCount - initialRefreshCount <= 3)
        #expect(store.snapshotRefreshCount - initialRefreshCount < 5)
    }
}
