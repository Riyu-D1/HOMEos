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

    // MARK: Summary capsules

    @Test func summaryCapsulesAreTruthfulAndCapabilityDriven() throws {
        let presentation = ShellSampleData.presentation
        #expect(presentation.dashboard.capsules.map(\.kind) == [.climate, .lights, .securityCamera, .integrations])

        let climate = try #require(presentation.dashboard.capsules.first { $0.kind == .climate })
        #expect(climate.valueText == "1 heating active")
        #expect(climate.detailText == "2 devices · 1 unavailable, stale or unknown")
        #expect(climate.tone == .warning)

        let lights = try #require(presentation.dashboard.capsules.first { $0.kind == .lights })
        // Kitchen and bedroom have evidenced lighting capabilities. The porch
        // light's power-only sample capability is deliberately not guessed as a
        // light merely from its product name/model.
        #expect(lights.valueText == "1 of 2 on")
        #expect(lights.detailText == nil)
        #expect(lights.tone == .success)

        let security = try #require(presentation.dashboard.capsules.first { $0.kind == .securityCamera })
        #expect(security.valueText == "No attention")
        #expect(security.detailText == "1 device")
        #expect(security.tone == .success)

        let integrations = try #require(presentation.dashboard.capsules.first { $0.kind == .integrations })
        #expect(integrations.valueText == "1 degraded")
        #expect(integrations.detailText == "Some capabilities may be uncertain.")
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

        let unsupported = try #require(tile(named: "Legacy Device", in: presentation))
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

        let kitchen = try #require(tile(named: "Kitchen Lamp", in: presentation))
        guard case .power(let kitchenCommand) = kitchen.bodyAction else {
            Issue.record("Expected current writable Kitchen Lamp to use quick power")
            return
        }
        #expect(kitchenCommand == .setPower(false))

        let bedroom = try #require(tile(named: "Bedroom Lamp", in: presentation))
        guard case .power(let bedroomCommand) = bedroom.bodyAction else {
            Issue.record("Expected current writable Bedroom Lamp to use quick power")
            return
        }
        #expect(bedroomCommand == .setPower(true))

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


    // MARK: Detail copy

    @Test func detailPresentationExplainsPendingOfflineAndReadOnlyStatesTruthfully() throws {
        var snapshot = liveSampleSnapshot()
        let key = PendingCommandKey(deviceID: SampleHomeData.bedroomLampOff.id, control: .power)
        snapshot.pendingCommands[key] = PendingCommand(
            key: key,
            command: .setPower(true),
            startedAt: SampleHomeData.referenceDate,
            timeoutAt: SampleHomeData.referenceDate.addingTimeInterval(10)
        )
        var rendered = presentation(for: snapshot)
        let bedroomDetail = try #require(rendered.detailsByDeviceID[SampleHomeData.bedroomLampOff.id])
        #expect(bedroomDetail.powerControl?.isEnabled == false)
        #expect(bedroomDetail.powerControl?.disabledExplanation == "A power change is already being sent. The result is not confirmed yet.")

        snapshot.pendingCommands = [:]
        rendered = presentation(for: snapshot)
        let officeDetail = try #require(rendered.detailsByDeviceID[SampleHomeData.officePlugOffline.id])
        #expect(officeDetail.availabilityExplanation.contains("offline or unreachable"))
        #expect(officeDetail.lastUpdatedText.contains("may be stale"))
        #expect(officeDetail.powerControl?.isEnabled == false)

        let sampleDetail = try #require(ShellSampleData.presentation.detailsByDeviceID[SampleHomeData.kitchenLampOn.id])
        #expect(sampleDetail.powerControl?.isEnabled == false)
        #expect(sampleDetail.powerControl?.disabledExplanation == "Sample device data is read-only.")
        #expect(sampleDetail.sampleNotice != nil)

        let doorbellDetail = try #require(ShellSampleData.presentation.detailsByDeviceID[SampleHomeData.frontDoorbell.id])
        let batteryRow = try #require(doorbellDetail.capabilityRows.first { $0.kind == .battery })
        #expect(batteryRow.valueText == "Battery 84%")
        #expect(batteryRow.symbolName == "battery.75")

        let thermostatDetail = try #require(rendered.detailsByDeviceID[SampleHomeData.hallThermostat.id])
        #expect(thermostatDetail.primaryValueText?.hasSuffix("°C") == true)
        #expect(thermostatDetail.primaryValueText?.contains("19") == true)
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
        #expect(unassigned.tiles.map(\.device.name) == ["Garden Sensor", "Legacy Device"])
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

    // MARK: Activity and integration rows

    @Test func activityRowsFilterLiveOnlyInvalidationsAndUseCoarseStaticTimestamps() {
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
        let rows = presentation(for: snapshot).activityRows
        #expect(rows.count == 1)
        #expect(rows.first?.kindTitle == "Command completed")
        #expect(rows.first?.timestampText == "5 min ago")
    }

    @Test func activityCopyDoesNotExposeAdapterIdentifiersOrDiagnosticDetail() {
        var snapshot = ShellSampleData.snapshot()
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
        let rows = presentation(for: snapshot).activityRows
        #expect(rows.count == 2)
        #expect(rows[0].summary == "Ring is degraded.")
        #expect(!rows[0].summary.contains("ring.main"))
        #expect(rows[1].summary == "Diagnostic information was recorded. Technical detail is in Diagnostics.")
        #expect(!rows[1].summary.contains("token-or-endpoint"))
    }

    @Test func integrationRowsCoverCanonicalKindsAndTruthfulHealthCopy() {
        let rows = ShellSampleData.presentation.integrations
        #expect(rows.map(\.kind) == [.tapo, .hive, .ring])
        #expect(rows.map(\.stateTitle) == ["Ready", "Ready", "Degraded"])
        let ring = rows.first { $0.kind == .ring }
        #expect(ring?.detailText.contains("Degraded") == true)
        #expect(ring?.detailText.contains("Diagnostics") == true)
    }



    @Test func degradedIntegrationCopyNamesAffectedCapabilitiesWhenKnown() {
        var snapshot = ShellSampleData.snapshot()
        snapshot.adapterHealth[SampleHomeData.ringIntegrationID] = AdapterHealth(
            state: .degraded,
            updatedAt: SampleHomeData.referenceDate,
            affectedCapabilities: [.dingEvents, .motionEvents]
        )
        let ring = presentation(for: snapshot).integrations.first { $0.kind == .ring }
        #expect(ring?.detailText.contains("Affected: motion events and doorbell events") == true)
        #expect(ring?.detailText.contains("not realtime") == true)
    }

    @Test func adapterHealthActivityCopyUsesGrammaticalStateSpecificText() {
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
        #expect(presentation(for: snapshot).activityRows.first?.summary == "Sample Ring needs sign-in.")
    }

    @Test func unconfiguredIntegrationRowsDoNotPretendInstancesExist() {
        var snapshot = ShellSampleData.snapshot()
        snapshot.integrations = []
        snapshot.adapterHealth = [:]
        let rows = presentation(for: snapshot).integrations

        #expect(rows.map(\.kind) == [.tapo, .hive, .ring])
        #expect(rows.allSatisfy { !$0.isConfigured && $0.healthState == .notConfigured })
        #expect(rows.allSatisfy { $0.stateTitle == "Not set up" })
        #expect(rows.allSatisfy { $0.detailText.contains("Open Diagnostics to sign in") })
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

    @Test func shellLayoutUsesCompactSidebarAndReservesAskBarSeamWithoutDrawingIt() {
        #expect(ShellLayout.sidebarWidth >= 260)
        #expect(ShellLayout.sidebarWidth <= 280)
        #expect(ShellLayout.askBarReservedBottomInset > 0)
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
