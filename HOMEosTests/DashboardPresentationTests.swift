import CoreGraphics
import Foundation
import HomeAppCore
import HomeCore
import Testing
@testable import HOMEos

/// Verifies dashboard grouping, mandatory favourites, truthful summary
/// capsules and future-overlay composition insets using deterministic sample
/// snapshots rather than a fake backend.
struct DashboardPresentationTests {
    private let locale = Locale(identifier: "en_US")

    private func presentation(
        devices: [Device] = SampleHomeData.devices,
        rooms: [Room] = SampleHomeData.rooms,
        favouriteDeviceIDs: Set<DeviceID> = [],
        pendingCommands: [PendingCommandKey: PendingCommand] = [:],
        commandErrors: [PendingCommandKey: CommandErrorState] = [:],
        adapterHealth: [IntegrationID: AdapterHealth] = SampleHomeData.adapterHealth,
        integrations: [IntegrationInstance] = SampleHomeData.integrations
    ) -> DashboardPresentation {
        DashboardPresenter.makePresentation(
            devices: devices,
            rooms: rooms,
            favouriteDeviceIDs: favouriteDeviceIDs,
            pendingCommands: pendingCommands,
            commandErrors: commandErrors,
            adapterHealth: adapterHealth,
            integrations: integrations,
            locale: locale,
            now: SampleHomeData.referenceDate
        )
    }

    // MARK: Favourites and room grouping

    @Test func favouritesAreSeparateAndNonFavouritesRemainGroupedByRoom() {
        let favouriteIDs: Set<DeviceID> = [
            SampleHomeData.officePlugOffline.id,
            SampleHomeData.kitchenLampOn.id
        ]
        let presentation = presentation(favouriteDeviceIDs: favouriteIDs)

        #expect(presentation.favourites.title == "Favourites")
        // Stable name ordering: Kitchen Lamp before Office Plug.
        #expect(presentation.favourites.tiles.map(\.id) == [
            SampleHomeData.kitchenLampOn.id,
            SampleHomeData.officePlugOffline.id
        ])
        #expect(presentation.favourites.tiles.allSatisfy { $0.showsRoomName })

        let allRoomTileIDs = presentation.roomSections.flatMap { $0.tiles.map(\.id) }
        #expect(!allRoomTileIDs.contains(SampleHomeData.kitchenLampOn.id))
        #expect(!allRoomTileIDs.contains(SampleHomeData.officePlugOffline.id))

        let kitchenSection = presentation.roomSections.first {
            $0.key == .room(RoomID(rawValue: "sample.room.kitchen"))
        }
        #expect(kitchenSection?.tiles.isEmpty == true)

        let officeSection = presentation.roomSections.first {
            $0.key == .room(RoomID(rawValue: "sample.room.office"))
        }
        #expect(officeSection?.tiles.map(\.id) == [SampleHomeData.washingMachinePlug.id])

        let unassigned = presentation.roomSections.last
        #expect(unassigned?.key == .unassigned)
        #expect(unassigned?.tiles.map(\.id) == [
            SampleHomeData.gardenSensorUnknown.id,
            SampleHomeData.legacyUnsupportedDevice.id
        ])
    }

    @Test func favouritesSectionExistsEvenWhenEmpty() {
        let presentation = presentation(favouriteDeviceIDs: [])

        // The section is structural rather than conditional: the view layer
        // can always render the owner-mandated Favourites section and an
        // honest empty state.
        #expect(presentation.favourites.title == "Favourites")
        #expect(presentation.favourites.tiles.isEmpty)
        #expect(presentation.favourites.isEmpty)
    }

    @Test func emptyKnownRoomsRemainVisibleInStableRoomOrder() {
        let emptyRoom = Room(
            id: "sample.room.empty",
            homeID: SampleHomeData.home.id,
            name: "Utility",
            sortOrder: 5
        )
        let presentation = presentation(rooms: SampleHomeData.rooms + [emptyRoom])

        #expect(presentation.roomSections.prefix(6).map(\.title) == [
            "Kitchen",
            "Bedroom",
            "Hall",
            "Office",
            "Outside",
            "Utility"
        ])
        let emptySection = presentation.roomSections.first { $0.key == .room(emptyRoom.id) }
        #expect(emptySection?.isEmpty == true)
        #expect(presentation.roomSections.last?.key == .unassigned)
    }

    @Test func pendingPowerSnapshotFlowsIntoMatchingRoomTile() {
        let device = SampleHomeData.bedroomLampOff
        let key = PendingCommandKey(deviceID: device.id, control: .power)
        let pending = PendingCommand(
            key: key,
            command: .setPower(true),
            startedAt: SampleHomeData.referenceDate,
            timeoutAt: SampleHomeData.referenceDate.addingTimeInterval(10)
        )
        let presentation = presentation(pendingCommands: [key: pending])
        let bedroom = presentation.roomSections.first {
            $0.key == .room(RoomID(rawValue: "sample.room.bedroom"))
        }
        let tile = bedroom?.tiles.first { $0.id == device.id }

        #expect(tile?.powerPresentation.status == .pending)
        #expect(tile?.visualState == .pending(requestedActive: true))
        #expect(tile?.isQuickPowerEnabled == false)
    }

    @Test func blockingAdapterCopyUsesOwningIntegrationDisplayName() {
        var health = SampleHomeData.adapterHealth
        health[SampleHomeData.tapoIntegrationID] = AdapterHealth(state: .needsAuthentication)
        let presentation = presentation(adapterHealth: health)
        let kitchenTile = presentation.roomSections
            .flatMap(\.tiles)
            .first { $0.id == SampleHomeData.kitchenLampOn.id }

        #expect(kitchenTile?.stateText.hasPrefix("Sign in required for Sample Tapo · Last known on, updated ") == true)
    }

    @Test func dashboardActionCompositionCallbacksRemainInjectable() {
        let presentation = presentation()
        let tile = presentation.roomSections
            .flatMap(\.tiles)
            .first { $0.id == SampleHomeData.kitchenLampOn.id }
        var powerActions: [DeviceID] = []
        var detailActions: [DeviceID] = []
        let view = HomeDashboardView(
            presentation: presentation,
            powerAction: { powerActions.append($0.id) },
            detailAction: { detailActions.append($0) }
        )

        if let tile {
            view.powerAction(tile)
            view.detailAction(tile.id)
        }

        // Actions are composition hooks: the dashboard does not own a detail
        // screen or an alternate command path.
        #expect(powerActions == [SampleHomeData.kitchenLampOn.id])
        #expect(detailActions == [SampleHomeData.kitchenLampOn.id])
    }

    // MARK: Summary capsules

    @Test func summaryCapsulesUseFixedOrderAndTruthfulSampleValues() {
        let presentation = presentation()
        let capsules = presentation.summaryCapsules

        #expect(capsules.map(\.kind) == [.climate, .lights, .securityCamera, .integrationHealth])

        let climate = capsules.first { $0.kind == .climate }
        #expect(climate?.title == "Climate")
        // Heating truth does not hide the unknown-connectivity temperature
        // sensor elsewhere in the climate group.
        #expect(climate?.value == "1 heating · 1 unavailable")
        #expect(climate?.emphasis == .warning)

        let lights = capsules.first { $0.kind == .lights }
        #expect(lights?.title == "Lights")
        // Porch Light is not counted merely because its name contains
        // “light”: it exposes power only, with no lighting capability.
        #expect(lights?.value == "1 of 2 on")
        #expect(lights?.emphasis == .neutral)

        let security = capsules.first { $0.kind == .securityCamera }
        #expect(security?.title == "Security")
        #expect(security?.value == "No attention reported")
        #expect(security?.emphasis == .neutral)

        let integrations = capsules.first { $0.kind == .integrationHealth }
        #expect(integrations?.title == "Integrations")
        #expect(integrations?.value == "1 degraded")
        #expect(integrations?.emphasis == .warning)
    }

    @Test func climateSummaryCombinesCurrentReportingWithUnavailableCount() {
        var devices = SampleHomeData.devices
        guard let thermostatIndex = devices.firstIndex(where: { $0.id == SampleHomeData.hallThermostat.id }) else {
            Issue.record("sample thermostat missing")
            return
        }
        devices[thermostatIndex].state[.heatingAction] = nil

        let presentation = presentation(devices: devices)
        let climate = presentation.summaryCapsules.first { $0.kind == .climate }

        #expect(climate?.value == "1 temperature reading · 1 unavailable")
        #expect(climate?.emphasis == .warning)
    }

    @Test func securitySummaryReportsOnlyFreshEvidenceBackedAttention() {
        var devices = SampleHomeData.devices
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

        let presentation = presentation(devices: devices)
        let security = presentation.summaryCapsules.first { $0.kind == .securityCamera }

        #expect(security?.value == "1 device reporting motion · 1 unavailable")
        #expect(security?.emphasis == .warning)
    }

    @Test func securitySummaryReportsUnavailableCameraEvenWithoutPersistentAttentionSensor() {
        var devices = SampleHomeData.devices
        guard let doorbellIndex = devices.firstIndex(where: { $0.id == SampleHomeData.frontDoorbell.id }) else {
            Issue.record("sample doorbell missing")
            return
        }
        devices[doorbellIndex].connectivity = .offline

        let presentation = presentation(devices: devices)
        let security = presentation.summaryCapsules.first { $0.kind == .securityCamera }

        #expect(security?.value == "1 unavailable")
        #expect(security?.emphasis == .warning)
    }

    @Test func securitySummaryDoesNotInventAttentionWhenPersistentStateIsMissing() {
        var devices = SampleHomeData.devices
        var contactWithoutState = SampleHomeData.gardenSensorUnknown
        contactWithoutState.id = "sample.tapo:contact"
        contactWithoutState.capabilities = [.contactSensor(ContactSensorCapability())]
        contactWithoutState.connectivity = .online
        contactWithoutState.state[.contactOpen] = nil
        devices.append(contactWithoutState)

        let presentation = presentation(devices: devices)
        let security = presentation.summaryCapsules.first { $0.kind == .securityCamera }

        #expect(security?.value == "1 state unknown")
        #expect(security?.emphasis == .warning)
    }

    @Test func integrationHealthNeverCountsBlockingCachedStateAsReady() {
        let offlineHealth: [IntegrationID: AdapterHealth] = [
            SampleHomeData.tapoIntegrationID: AdapterHealth(state: .offline),
            SampleHomeData.hiveIntegrationID: AdapterHealth(state: .needsAuthentication),
            SampleHomeData.ringIntegrationID: AdapterHealth(state: .ready)
        ]
        let presentation = presentation(adapterHealth: offlineHealth)
        let integrations = presentation.summaryCapsules.first { $0.kind == .integrationHealth }

        #expect(integrations?.value == "2 need attention")
        #expect(integrations?.emphasis == .warning)
    }

    @Test func degradedIntegrationSummaryUsesStructuredAffectedCapabilitiesNotRawMessage() {
        var health = SampleHomeData.adapterHealth
        health[SampleHomeData.ringIntegrationID] = AdapterHealth(
            state: .degraded,
            message: "raw endpoint implementation detail must not be copied",
            affectedCapabilities: [.motionEvents, .dingEvents]
        )
        let presentation = presentation(adapterHealth: health)
        let integrations = presentation.summaryCapsules.first { $0.kind == .integrationHealth }

        #expect(integrations?.value == "1 degraded · event history uncertain")
        #expect(integrations?.value.contains("endpoint") == false)
        #expect(integrations?.emphasis == .warning)
    }

    @Test func degradedRingNativeBaselineCombinesCameraMediaAndEventHistoryUncertainty() {
        var health = SampleHomeData.adapterHealth
        health[SampleHomeData.ringIntegrationID] = AdapterHealth(
            state: .degraded,
            message: "raw endpoint implementation detail must not be copied",
            affectedCapabilities: [.camera, .motionEvents, .dingEvents]
        )
        let presentation = presentation(adapterHealth: health)
        let integrations = presentation.summaryCapsules.first { $0.kind == .integrationHealth }

        #expect(integrations?.value == "1 degraded · camera media and event history uncertain")
        #expect(integrations?.value.contains("endpoint") == false)
        #expect(integrations?.emphasis == .warning)
    }

    @Test func mixedBlockingAndDegradedIntegrationHealthKeepsBothStatesVisible() {
        let health: [IntegrationID: AdapterHealth] = [
            SampleHomeData.tapoIntegrationID: AdapterHealth(state: .offline),
            SampleHomeData.hiveIntegrationID: AdapterHealth(state: .ready),
            SampleHomeData.ringIntegrationID: AdapterHealth(
                state: .degraded,
                affectedCapabilities: [.motionEvents, .dingEvents]
            )
        ]
        let presentation = presentation(adapterHealth: health)
        let integrations = presentation.summaryCapsules.first { $0.kind == .integrationHealth }

        #expect(integrations?.value == "1 needs attention · 1 degraded · event history uncertain")
        #expect(integrations?.emphasis == .warning)
    }

    @Test func degradedRingEventHistoryMakesSecurityAttentionUncertaintyExplicit() {
        var health = SampleHomeData.adapterHealth
        health[SampleHomeData.ringIntegrationID] = AdapterHealth(
            state: .degraded,
            message: "raw endpoint implementation detail must not be copied",
            affectedCapabilities: [.motionEvents, .dingEvents]
        )

        let presentation = presentation(adapterHealth: health)
        let security = presentation.summaryCapsules.first { $0.kind == .securityCamera }

        #expect(security?.value == "Event history uncertain")
        #expect(security?.emphasis == .warning)
        #expect(security?.value.contains("endpoint") == false)
    }

    // MARK: Layout composition invariants

    @Test func futureAskOverlayInsetIsMinimalButProtectsFinalRowHitTargets() {
        // The reservation is exactly the minimum 44 pt interactive height plus
        // one 12 pt tile-spacing gap when no safe-area inset is present. The
        // real future bar can request a larger measured height; no fake bar is
        // represented here.
        #expect(DashboardCompositionLayout.bottomContentInset(safeAreaBottom: 0) == 56)
        #expect(DashboardCompositionLayout.bottomContentInset(safeAreaBottom: 10) == 66)
        #expect(DashboardCompositionLayout.bottomContentInset(safeAreaBottom: 0, overlayHeight: 64) == 76)
        #expect(DashboardCompositionLayout.bottomContentInset(safeAreaBottom: -5, overlayHeight: -10) == Theme.Spacing.tileSpacing)
    }

    @Test func summaryCapsuleColumnsWrapInsteadOfHorizontallyScrolling() {
        #expect(DashboardSummaryLayout.columnCount(availableWidth: 768, isAccessibilityTextSize: false) == 4)
        #expect(DashboardSummaryLayout.columnCount(availableWidth: 747, isAccessibilityTextSize: false) == 2)
        #expect(DashboardSummaryLayout.columnCount(availableWidth: 320, isAccessibilityTextSize: false) == 1)
        #expect(DashboardSummaryLayout.columnCount(availableWidth: 1024, isAccessibilityTextSize: true) == 1)
    }
}
