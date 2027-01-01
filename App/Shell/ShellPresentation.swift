import Foundation
import HomeAppCore
import HomeCore

// MARK: - Shell input snapshot

/// Whether the shell is rendering authoritative backend snapshots or the
/// deliberately read-only app-owned sample snapshot used by UI tests and
/// screenshots.
enum ShellDataMode: String, Equatable, Sendable {
    case live
    case sampleReadOnly

    var isReadOnlySample: Bool { self == .sampleReadOnly }
}

/// Flat value input at the shell boundary. Production snapshots are copied
/// from the single started `HomeStore`; sample snapshots are copied from
/// `SampleHomeData` plus explicitly sample-labelled presentation events. Views
/// do not read backend actors directly.
struct ShellSnapshot: Equatable {
    var homes: [Home]
    var rooms: [Room]
    var devices: [Device]
    var integrations: [IntegrationInstance]
    var adapterHealth: [IntegrationID: AdapterHealth]
    var loadingState: LoadingState
    var favouriteDeviceIDs: Set<DeviceID>
    var pendingCommands: [PendingCommandKey: PendingCommand]
    var commandErrors: [PendingCommandKey: CommandErrorState]
    var recentActivity: [HomeEvent]
    var mode: ShellDataMode
    var generatedAt: Date

    /// `generatedAt` is an input for coarse copy when meaningful state changes,
    /// not a continuously ticking clock. Ignoring it here is what prevents a
    /// perpetual rebuild on every `HomeStore.objectWillChange` burst while the
    /// shell deliberately avoids per-view timers.
    static func == (lhs: ShellSnapshot, rhs: ShellSnapshot) -> Bool {
        lhs.homes == rhs.homes
            && lhs.rooms == rhs.rooms
            && lhs.devices == rhs.devices
            && lhs.integrations == rhs.integrations
            && lhs.adapterHealth == rhs.adapterHealth
            && lhs.loadingState == rhs.loadingState
            && lhs.favouriteDeviceIDs == rhs.favouriteDeviceIDs
            && lhs.pendingCommands == rhs.pendingCommands
            && lhs.commandErrors == rhs.commandErrors
            && lhs.recentActivity == rhs.recentActivity
            && lhs.mode == rhs.mode
    }
}

// MARK: - Navigation presentation

enum ShellDestination: Hashable, Identifiable {
    case dashboard
    case favourites
    case activity
    case integrations
    case settings
    case room(RoomGroupKey)

    var id: String {
        switch self {
        case .dashboard: return "dashboard"
        case .favourites: return "favourites"
        case .activity: return "activity"
        case .integrations: return "integrations"
        case .settings: return "settings"
        case .room(.room(let roomID)): return "room.\(roomID.rawValue)"
        case .room(.unassigned): return "room.unassigned"
        }
    }

    var title: String {
        switch self {
        case .dashboard: return "Dashboard"
        case .favourites: return "Favourites"
        case .activity: return "Activity"
        case .integrations: return "Integrations"
        case .settings: return "Settings"
        case .room: return "Room"
        }
    }
}

enum ShellDetailKind: Equatable {
    case dashboard(focus: RoomGroupKey?)
    case favourites
    case activity
    case integrations
    case settings
}

/// Pure navigation mapping. The important product invariant is that selecting
/// a room changes the dashboard's focus/scroll target; it never swaps the
/// dashboard for a narrow room-only screen.
enum ShellNavigationPresentation {
    static let fixedDestinations: [ShellDestination] = [
        .dashboard, .favourites, .activity, .integrations, .settings
    ]

    static func detailKind(for destination: ShellDestination?) -> ShellDetailKind {
        guard let destination else { return .dashboard(focus: nil) }
        switch destination {
        case .dashboard:
            return .dashboard(focus: nil)
        case .favourites:
            return .favourites
        case .activity:
            return .activity
        case .integrations:
            return .integrations
        case .settings:
            return .settings
        case .room(let key):
            return .dashboard(focus: key)
        }
    }

    static func destination(forRoomGroup key: RoomGroupKey) -> ShellDestination {
        .room(key)
    }

    /// Removes a selection whose room disappeared after an authoritative
    /// snapshot. Fixed destinations always remain valid; a missing room falls
    /// back to the truthful whole-dashboard destination rather than focusing a
    /// section that no longer exists.
    static func sanitizedSelection(
        _ selection: ShellDestination?,
        availableRooms: [SidebarRoomPresentation]
    ) -> ShellDestination? {
        guard case .room(let key) = selection else { return selection }
        return availableRooms.contains(where: { $0.key == key }) ? selection : .dashboard
    }
}

struct SidebarRoomPresentation: Identifiable, Equatable {
    var key: RoomGroupKey
    var title: String
    var deviceCount: Int

    var id: RoomGroupKey { key }

    var countText: String {
        deviceCount == 1 ? "1 device" : "\(deviceCount) devices"
    }
}

// MARK: - Tile presentation

/// Kept as a shell-facing name for source compatibility. The decision itself
/// lives in `HomeCore.DeviceAvailability` and is also used by HomeStore.
typealias ShellDeviceAvailability = DeviceAvailability

enum TileDetailOpenReason: String, Equatable, Sendable {
    case noWritablePower
    case powerUnavailable
    case readOnlySample
    case pendingCommand
    /// Apple Home style: a light's tile opens its controls; power is in the sheet.
    case lightControls
}

enum TileBodyAction: Equatable, Sendable {
    case power(DeviceCommand)
    case detail(TileDetailOpenReason)

    var isPower: Bool {
        if case .power = self { return true }
        return false
    }
}

enum ShellAccentCategory: String, Equatable, Sendable {
    case lights
    case climateHeating
    case climateCooling
    case securityCamera
    case plugs
    case neutral
}

struct CommandErrorPresentation: Equatable, Sendable {
    var title: String
    var message: String
    var canRetry: Bool
}

struct DeviceTilePresentation: Identifiable, Equatable {
    var device: Device
    var roomName: String?
    var integrationKind: IntegrationKind?
    var symbolSpec: SymbolSpec
    var accentCategory: ShellAccentCategory
    var stateText: String
    var visualState: TileVisualState
    var bodyAction: TileBodyAction
    var pendingRequestedPower: Bool?
    var commandError: CommandErrorState?
    var commandErrorPresentation: CommandErrorPresentation?
    var isFavourite: Bool
    var availability: ShellDeviceAvailability
    var accessibilityLabel: String
    var accessibilityValue: String
    var accessibilityHint: String
    var detailAccessibilityLabel: String

    var id: DeviceID { device.id }

    var isPending: Bool {
        visualState.isPending
    }
}

// MARK: - Summary and section presentation

enum SummaryTone: String, Equatable, Sendable {
    case neutral
    case success
    case warning
    case critical
}

struct SummaryCapsulePresentation: Identifiable, Equatable {
    enum Kind: String, Equatable, Sendable {
        case climate
        case lights
        case securityCamera
        case integrations
    }

    var kind: Kind
    var title: String
    var valueText: String
    var detailText: String?
    var systemImageName: String
    var tone: SummaryTone

    var id: String { kind.rawValue }
}

struct DeviceSectionPresentation: Identifiable, Equatable {
    var key: RoomGroupKey?
    var title: String
    var countText: String
    var emptyText: String?
    var footnoteText: String?
    var tiles: [DeviceTilePresentation]
    var onlyFavouritesRemain = false
    var explicitID: String

    var id: String { explicitID }
}

struct DashboardPresentation: Equatable {
    var capsules: [SummaryCapsulePresentation]
    /// Ring cameras get a dedicated fixed-height media row above the
    /// accessory grid instead of mixing with 4-column accessory tiles.
    var cameraTiles: [DeviceTilePresentation] = []
    var favourites: DeviceSectionPresentation
    var rooms: [DeviceSectionPresentation]
    var emptyText: String?
    var sampleNotice: String?
}

// MARK: - Detail presentation

/// Latest structured command failure selected for a detail surface. The stored
/// error remains available for retry/dismiss routing, while `copy` is concise
/// shell-owned user copy that never includes adapter/backend error text.
struct ShellDeviceCommandFailurePresentation: Identifiable, Equatable {
    var error: CommandErrorState
    var copy: String
    var canRetry: Bool

    var id: UUID { error.id }
}

/// Canonical inputs required by the reusable F5 detail component plus the
/// small amount of shell chrome state (favourite/sample/error routing) that the
/// shell owns around it. No adapter object, controller or mutable backend
/// reference crosses this boundary.
struct ShellDeviceDetailPresentation: Identifiable, Equatable {
    var device: Device
    var roomName: String?
    var integrationKind: IntegrationKind?
    var events: [DeviceDetailEvent]
    var executionState: DeviceDetailExecutionState
    var commandFailure: ShellDeviceCommandFailurePresentation?
    var isFavourite: Bool
    var sampleNotice: String?
    var now: Date
    /// The same availability decision used by tiles and HomeStore command
    /// submission. Detail controls disable when it is not `current`.
    var availability: DeviceAvailability
    /// Complete room list for the native room-assignment control in the sheet.
    var availableRooms: [Room]

    var id: DeviceID { device.id }
}

// MARK: - Activity and integration presentation

/// The narrow snapshot fields that can invalidate the live integrations
/// coordinator. It is not itself integration UI copy; the reusable coordinator
/// remains responsible for its own truthfully reloaded snapshots.
struct ShellIntegrationInvalidationInput: Equatable {
    var integrations: [IntegrationInstance]
    var adapterHealth: [IntegrationID: AdapterHealth]
    var refreshingIntegrationIDs: Set<IntegrationID>
}

// MARK: - Complete shell presentation

struct ShellPresentation: Equatable {
    var mode: ShellDataMode
    var generatedAt: Date
    /// Every room, including rooms that currently have no devices. Settings
    /// room management needs the full inventory rather than sidebar groups.
    var rooms: [Room]
    var sidebarRooms: [SidebarRoomPresentation]
    var dashboard: DashboardPresentation
    var favourites: DeviceSectionPresentation
    var activityTimeline: ActivityTimelineModel
    var integrationInvalidationInput: ShellIntegrationInvalidationInput
    /// Non-nil only in deterministic sample mode. Its action availability has
    /// already been reduced to read-only values; live integrations never use
    /// this static state and instead belong to the live coordinator.
    var readOnlyIntegrationListState: IntegrationListViewState?
    var detailsByDeviceID: [DeviceID: ShellDeviceDetailPresentation]
}

// MARK: - Presentation factory

/// Incremental presentation builder used by the live shell. Unchanged
/// dashboard/favourites/room sections and the activity timeline are reused
/// across store ticks, and detail models are built only for the device whose
/// sheet is actually open (or for every device in one-shot factory calls used
/// by sample data and tests).
struct ShellPresentationCache {
    private var previousSnapshot: ShellSnapshot?
    private var previousPresentation: ShellPresentation?

    mutating func makePresentation(
        snapshot: ShellSnapshot,
        detailDeviceIDs: Set<DeviceID>
    ) -> ShellPresentation {
        let sectionsReusable = previousPresentation != nil
            && previousSnapshot.map { ShellPresentationFactory.sectionsEquivalent($0, snapshot) } == true
        let activityReusable = sectionsReusable
            && previousSnapshot.map { ShellPresentationFactory.activityInputsEquivalent($0, snapshot) } == true

        let base: ShellPresentation
        if sectionsReusable, let previousPresentation {
            base = previousPresentation
        } else {
            base = ShellPresentationFactory.makeSectionsPresentation(snapshot: snapshot)
        }

        let activityTimeline: ActivityTimelineModel
        if activityReusable, let previousPresentation {
            activityTimeline = previousPresentation.activityTimeline
        } else if sectionsReusable {
            // Sections were reused, so `base.activityTimeline` is the old one;
            // activity changed independently and must be rebuilt.
            activityTimeline = ShellPresentationFactory.makeActivityTimeline(snapshot: snapshot)
        } else {
            activityTimeline = base.activityTimeline
        }

        // Only resolve the device (or devices) the UI is actually presenting.
        let presentDeviceIDs = Set(snapshot.devices.map(\.id))
        let details = Dictionary(uniqueKeysWithValues: detailDeviceIDs
            .intersection(presentDeviceIDs)
            .compactMap { id -> (DeviceID, ShellDeviceDetailPresentation)? in
                guard let device = snapshot.devices.first(where: { $0.id == id }) else { return nil }
                return (id, ShellPresentationFactory.makeDetailPresentation(device: device, snapshot: snapshot))
            })

        let result = ShellPresentation(
            mode: snapshot.mode,
            generatedAt: snapshot.generatedAt,
            rooms: base.rooms,
            sidebarRooms: base.sidebarRooms,
            dashboard: base.dashboard,
            favourites: base.favourites,
            activityTimeline: activityTimeline,
            integrationInvalidationInput: base.integrationInvalidationInput,
            readOnlyIntegrationListState: base.readOnlyIntegrationListState,
            detailsByDeviceID: details
        )
        previousSnapshot = snapshot
        previousPresentation = result
        return result
    }
}

enum ShellPresentationFactory {
    static func makePresentation(snapshot: ShellSnapshot) -> ShellPresentation {
        var cache = ShellPresentationCache()
        return cache.makePresentation(
            snapshot: snapshot,
            detailDeviceIDs: Set(snapshot.devices.map(\.id))
        )
    }

    /// Builds every section unconditionally. The live cache calls this only
    /// when a meaningful section input changed; observation-only updates
    /// (freshness timestamps) reuse the previous sections.
    static func makeSectionsPresentation(snapshot: ShellSnapshot) -> ShellPresentation {
        // The design contract groups *non-favourite* devices by room; the
        // owner-mandated Favourites section above the rooms is not a duplicate
        // strip of tiles that also remain in place below.
        let nonFavouriteDevices = snapshot.devices.filter { !snapshot.favouriteDeviceIDs.contains($0.id) }
        var roomGroups = HomeModelOrganization.roomGroups(devices: nonFavouriteDevices, rooms: snapshot.rooms)
        // Sidebar/count copy describes the real room membership, while the
        // dashboard room sections intentionally contain only non-favourites.
        // Keeping both groupings separate prevents a favourited room device
        // from making its room look empty or absent.
        let allDeviceRoomGroups = HomeModelOrganization.roomGroups(devices: snapshot.devices, rooms: snapshot.rooms)
        let allDeviceCountsByRoom = Dictionary(uniqueKeysWithValues: allDeviceRoomGroups.map { ($0.key, $0.devices.count) })
        if (allDeviceCountsByRoom[.unassigned] ?? 0) > 0,
           !roomGroups.contains(where: { $0.key == .unassigned }) {
            roomGroups.append(RoomDeviceGroup(key: .unassigned, room: nil, devices: []))
        }
        let roomNames = Dictionary(uniqueKeysWithValues: snapshot.rooms.map { ($0.id, $0.name) })
        let tilesByID = Dictionary(uniqueKeysWithValues: snapshot.devices.map { device in
            let tile = makeTilePresentation(device: device, snapshot: snapshot, roomNames: roomNames)
            return (device.id, tile)
        })

        let favouriteDevices = HomeModelOrganization.favouriteDevices(
            devices: snapshot.devices,
            favouriteDeviceIDs: snapshot.favouriteDeviceIDs
        )
        let favouriteTiles = favouriteDevices.compactMap { tilesByID[$0.id] }
        let favouriteSection = DeviceSectionPresentation(
            key: nil,
            title: "Favourites",
            countText: countText(favouriteTiles.count),
            emptyText: favouriteTiles.isEmpty
                ? "No favourites on this iPad yet. Open a device and choose Add favourite."
                : nil,
            footnoteText: "Stored only in this app on this iPad.",
            tiles: favouriteTiles,
            explicitID: "favourites"
        )

        let roomSections = roomGroups.map { group in
            let title = group.room?.name ?? "Unassigned"
            let tiles = group.devices.compactMap { tilesByID[$0.id] }
            let totalRoomDeviceCount = allDeviceCountsByRoom[group.key] ?? 0
            let onlyFavouritesRemain = tiles.isEmpty && totalRoomDeviceCount > 0
            return DeviceSectionPresentation(
                key: group.key,
                title: title,
                countText: onlyFavouritesRemain ? "In Favourites" : countText(tiles.count),
                emptyText: tiles.isEmpty ? emptyRoomText(
                    title: title,
                    isUnassigned: group.room == nil,
                    onlyFavouritesRemain: onlyFavouritesRemain
                ) : nil,
                footnoteText: group.room == nil ? "Devices that are not assigned to a room." : nil,
                tiles: tiles,
                onlyFavouritesRemain: onlyFavouritesRemain,
                explicitID: sectionID(for: group.key)
            )
        }

        let sidebarRooms = allDeviceRoomGroups.map { group in
            SidebarRoomPresentation(
                key: group.key,
                title: group.room?.name ?? "Unassigned",
                deviceCount: group.devices.count
            )
        }

        let cameraTiles = snapshot.devices.compactMap { device -> DeviceTilePresentation? in
            guard let tile = tilesByID[device.id],
                  tile.integrationKind == .ring,
                  device.supports(.camera) else { return nil }
            return tile
        }

        return ShellPresentation(
            mode: snapshot.mode,
            generatedAt: snapshot.generatedAt,
            rooms: snapshot.rooms,
            sidebarRooms: sidebarRooms,
            dashboard: DashboardPresentation(
                capsules: makeSummaryCapsules(snapshot: snapshot),
                cameraTiles: cameraTiles,
                favourites: favouriteSection,
                rooms: roomSections,
                emptyText: dashboardEmptyText(snapshot: snapshot),
                sampleNotice: snapshot.mode.isReadOnlySample ? sampleModeNotice : nil
            ),
            favourites: favouriteSection,
            // Activity mapping is part of snapshot invalidation: the timeline
            // receives this immutable model and owns neither a stream nor timers.
            activityTimeline: ActivityPresentationMapper.makeModel(
                events: activityEventsForPresentation(snapshot: snapshot),
                referenceDate: snapshot.generatedAt
            ),
            integrationInvalidationInput: ShellIntegrationInvalidationInput(
                integrations: snapshot.integrations,
                adapterHealth: snapshot.adapterHealth,
                refreshingIntegrationIDs: snapshot.loadingState.refreshingIntegrationIDs
            ),
            readOnlyIntegrationListState: snapshot.mode.isReadOnlySample
                ? makeReadOnlyIntegrationListState(snapshot: snapshot)
                : nil,
            detailsByDeviceID: [:]
        )
    }

    /// Section inputs that genuinely affect tiles/rooms/summary cards.
    /// Observation-only mutations (`observedAt`, `updatedAt` with unchanged
    /// values) must not force a dashboard rebuild on every poll.
    static func sectionsEquivalent(_ lhs: ShellSnapshot, _ rhs: ShellSnapshot) -> Bool {
        lhs.rooms == rhs.rooms
            && normalizedDevices(lhs.devices) == normalizedDevices(rhs.devices)
            && lhs.integrations == rhs.integrations
            && lhs.adapterHealth == rhs.adapterHealth
            && lhs.loadingState == rhs.loadingState
            && lhs.favouriteDeviceIDs == rhs.favouriteDeviceIDs
            && lhs.pendingCommands == rhs.pendingCommands
            && lhs.commandErrors == rhs.commandErrors
            && lhs.mode == rhs.mode
    }

    static func activityInputsEquivalent(_ lhs: ShellSnapshot, _ rhs: ShellSnapshot) -> Bool {
        guard lhs.recentActivity == rhs.recentActivity,
              lhs.integrations == rhs.integrations,
              lhs.devices.count == rhs.devices.count else { return false }
        return zip(lhs.devices, rhs.devices).allSatisfy { lhsDevice, rhsDevice in
            lhsDevice.id == rhsDevice.id && lhsDevice.name == rhsDevice.name
        }
    }

    private static func normalizedDevices(_ devices: [Device]) -> [Device] {
        devices.map { device in
            var copy = device
            copy.state.observedAt = nil
            copy.state.updatedAt = .distantPast
            return copy
        }
    }

    static func makeActivityTimeline(snapshot: ShellSnapshot) -> ActivityTimelineModel {
        ActivityPresentationMapper.makeModel(
            events: activityEventsForPresentation(snapshot: snapshot),
            referenceDate: snapshot.generatedAt
        )
    }

    static let sampleModeNotice = "Sample data for layout validation. Tiles are read-only here; startup and Diagnostics still use the real HOMEos runtime."

    private static func countText(_ count: Int) -> String {
        count == 1 ? "1 device" : "\(count) devices"
    }

    private static func dashboardEmptyText(snapshot: ShellSnapshot) -> String? {
        guard snapshot.devices.isEmpty else { return nil }
        if snapshot.integrations.isEmpty {
            return "No devices yet. Sign in to an integration from Integrations; HOMEos will only show capabilities the integration actually reports."
        }
        if snapshot.loadingState.isBusy {
            return "No devices are reported yet. HOMEos is checking configured integrations; cached or confirmed devices will appear here without claiming continuous realtime state."
        }
        return "No devices are currently reported by the configured integrations. Check integration health in Integrations."
    }

    private static func emptyRoomText(title: String, isUnassigned: Bool, onlyFavouritesRemain: Bool) -> String {
        if onlyFavouritesRemain {
            return isUnassigned
                ? "Unassigned devices are shown in Favourites."
                : "Devices assigned to \(title) are shown in Favourites."
        }
        return isUnassigned ? "No unassigned devices." : "No devices in \(title) yet."
    }

    static func sectionID(for key: RoomGroupKey) -> String {
        switch key {
        case .room(let roomID): return "room.\(roomID.rawValue)"
        case .unassigned: return "room.unassigned"
        }
    }

    // MARK: Tile factory

    static func makeTilePresentation(
        device: Device,
        snapshot: ShellSnapshot,
        roomNames: [RoomID: String]
    ) -> DeviceTilePresentation {
        let health = snapshot.adapterHealth[device.integrationID]
        let availability = ShellDeviceAvailability.resolve(device: device, adapterHealth: health)
        let pendingKey = PendingCommandKey(deviceID: device.id, control: .power)
        let pending = snapshot.pendingCommands[pendingKey]
        let error = snapshot.commandErrors[pendingKey]
        let powerPresentation = DevicePowerPresenter.presentation(
            for: device,
            pendingCommand: pending,
            adapterHealth: health
        )
        let writablePower = hasWritablePower(device)
        let bodyAction = tileBodyAction(
            device: device,
            writablePower: writablePower,
            availability: availability,
            powerPresentation: powerPresentation,
            mode: snapshot.mode
        )
        let visualState = tileVisualState(
            device: device,
            writablePower: writablePower,
            availability: availability,
            powerPresentation: powerPresentation
        )
        let stateText = tileStateText(
            device: device,
            availability: availability,
            powerPresentation: powerPresentation,
            adapterHealth: health
        )
        let roomName = device.roomID.flatMap { roomNames[$0] }
        let accessibilityLabel = [device.name, roomName].compactMap { $0 }.joined(separator: ", ")
        let accessibilityValue: String
        if case .pending(let requestedActive) = visualState {
            accessibilityValue = TilePendingPresentation.pendingAccessibilityValue(turningOn: requestedActive)
        } else {
            accessibilityValue = stateText
        }
        let accessibilityHint: String
        switch bodyAction {
        case .power:
            accessibilityHint = "Power button"
        case .detail:
            accessibilityHint = "Opens controls"
        }

        let integrationKind = snapshot.integrations.first { $0.id == device.integrationID }?.kind
            ?? DeviceDetailPresentation.resolvedIntegrationKind(device: device, explicit: nil)
        return DeviceTilePresentation(
            device: device,
            roomName: roomName,
            integrationKind: integrationKind,
            symbolSpec: primarySymbolSpec(for: device),
            accentCategory: accentCategory(for: device, availability: availability),
            stateText: stateText,
            visualState: visualState,
            bodyAction: bodyAction,
            pendingRequestedPower: pending?.requestedPowerState,
            commandError: error,
            commandErrorPresentation: error.map { commandErrorPresentation(for: $0, deviceName: device.name) },
            isFavourite: snapshot.favouriteDeviceIDs.contains(device.id),
            availability: availability,
            accessibilityLabel: accessibilityLabel,
            accessibilityValue: accessibilityValue,
            accessibilityHint: accessibilityHint,
            detailAccessibilityLabel: "Open \(device.name) controls"
        )
    }

    static func hasWritablePower(_ device: Device) -> Bool {
        guard let capability = device.capability(.power),
              case .power(let power) = capability else {
            return false
        }
        return power.isWritable
    }

    static func tileBodyAction(
        device: Device,
        writablePower: Bool,
        availability: ShellDeviceAvailability,
        powerPresentation: DevicePowerPresentation,
        mode: ShellDataMode
    ) -> TileBodyAction {
        guard writablePower else {
            return .detail(.noWritablePower)
        }
        guard !mode.isReadOnlySample else {
            return .detail(.readOnlySample)
        }
        guard availability == .current else {
            return .detail(.powerUnavailable)
        }
        guard powerPresentation.status != .pending else {
            // Do not submit a competing opposite command while the first
            // request is unconfirmed. Detail explains the in-flight state.
            return .detail(.pendingCommand)
        }
        guard let confirmedPower = powerPresentation.confirmedPower else {
            return .detail(.powerUnavailable)
        }
        // Capability-driven, not model-driven: anything with brightness,
        // colour or effects opens its sheet; power-only plugs stay tap-to-toggle.
        if isLightCapable(device) {
            return .detail(.lightControls)
        }
        return .power(.setPower(!confirmedPower))
    }

    /// A Ring Chime Pro is a status accessory: it has no writable control, so
    /// its tile is active only while Ring reports it connected.
    static func isChime(_ device: Device) -> Bool {
        device.metadata["ring.chime"] == "true"
    }

    private static func chimeIsConnected(_ device: Device) -> Bool {
        if device.metadata["ring.connection"] == "offline" { return false }
        if let online = device.state[.online]?.boolValue { return online }
        return device.state.isReachable
    }

    private static func tileVisualState(
        device: Device,
        writablePower: Bool,
        availability: ShellDeviceAvailability,
        powerPresentation: DevicePowerPresentation
    ) -> TileVisualState {
        if isChime(device) {
            guard availability == .current else { return .off }
            return chimeIsConnected(device) ? .on : .off
        }
        if writablePower {
            switch powerPresentation.status {
            case .on:
                return .on
            case .pending:
                return .pending(requestedActive: powerPresentation.requestedPower ?? false)
            case .unsupported, .offline, .stale, .unknown, .off:
                return .off
            }
        }
        guard availability == .current else {
            return .off
        }
        // Read-only power is not a writable quick control, but a confirmed
        // power value is still truthful device state and must not be rendered
        // as off merely because the control is unavailable.
        if let confirmedPower = device.state[.power]?.boolValue {
            return confirmedPower ? .on : .off
        }
        return nonPowerDeviceIsActive(device) ? .on : .off
    }

    private static func nonPowerDeviceIsActive(_ device: Device) -> Bool {
        if device.state[.heatingAction]?.stringValue == HeatingAction.heating.rawValue { return true }
        if device.state[.hotWaterMode]?.stringValue == HotWaterMode.manual.rawValue { return true }
        // Heat on Demand being enabled is a setting, not active heating; it is
        // shown separately and never makes the zone look like it is heating.
        if device.state[.cameraLightOn]?.boolValue == true { return true }
        if device.state[.sirenActive]?.boolValue == true { return true }
        if device.state[.motionDetected]?.boolValue == true { return true }
        if device.state[.contactOpen]?.boolValue == true { return true }
        return false
    }

    private static func tileStateText(
        device: Device,
        availability: ShellDeviceAvailability,
        powerPresentation: DevicePowerPresentation,
        adapterHealth: AdapterHealth?
    ) -> String {
        if device.capabilities.isEmpty {
            return "Unsupported device"
        }
        if isChime(device) {
            switch availability {
            case .current:
                return chimeIsConnected(device) ? "Connected · chime only" : "Disconnected"
            case .offline:
                return "Offline"
            case .stale:
                return "May be stale"
            case .unsupported:
                return "Unsupported integration"
            case .unknown:
                return "State unknown"
            }
        }
        switch availability {
        case .unsupported:
            return "Unsupported integration"
        case .offline:
            if adapterHealth?.state == .needsAuthentication {
                return "Sign in required"
            }
            if adapterHealth?.state == .notConfigured {
                return "Integration not set up"
            }
            if let lastKnown = powerPresentation.lastKnownPower {
                return "Offline · last known \(lastKnown ? "On" : "Off")"
            }
            if device.supports(.camera), device.metadata["ring.connection"] == "offline" {
                return "Offline · Ring reports disconnected"
            }
            return "Offline"
        case .stale:
            if let lastKnown = powerPresentation.lastKnownPower {
                return "May be stale · last known \(lastKnown ? "On" : "Off")"
            }
            return "May be stale"
        case .unknown:
            return "State unknown"
        case .current:
            break
        }

        if powerPresentation.status == .pending {
            if let confirmed = powerPresentation.confirmedPower {
                return "Last confirmed \(confirmed ? "On" : "Off")"
            }
            return "State unknown"
        }
        return currentStateText(device: device)
    }

    private static func currentStateText(device: Device) -> String {
        if let power = device.state[.power]?.boolValue {
            guard power else { return "Off" }
            if let brightness = device.state[.brightnessPercent]?.intValue {
                return "On · \(brightness)%"
            }
            if let watts = device.state[.energyWatts]?.doubleValue, watts > 0 {
                return "On · \(formatWatts(watts))"
            }
            return "On"
        }

        if device.supports(.thermostat) {
            let temperature = device.state[.temperatureCelsius]?.doubleValue
            let action = device.state[.heatingAction]?.stringValue
            let temperatureText = temperature.map { formatCelsius($0) }
            let boostMinutes = device.state[.boostRemainingMinutes]?.intValue ?? 0
            let heatingText: String
            switch action {
            case HeatingAction.heating.rawValue:
                heatingText = temperatureText.map { "Heating · \($0)" } ?? "Heating"
            case HeatingAction.idle.rawValue:
                heatingText = temperatureText.map { "Idle · \($0)" } ?? "Idle"
            case HeatingAction.off.rawValue:
                heatingText = temperatureText.map { "Off · \($0)" } ?? "Off"
            default:
                if let temperatureText {
                    heatingText = temperatureText
                } else if let target = device.state[.targetTemperatureCelsius]?.doubleValue {
                    heatingText = "Target \(formatCelsius(target))"
                } else {
                    heatingText = "State unknown"
                }
            }
            // Heat on Demand is a separate zone setting and is reported on its
            // own, never folded into the heating action.
            let heatOnDemandText: String? = device.supports(.heatOnDemand)
                ? device.state[.heatOnDemandEnabled]?.boolValue.map { $0 ? "Heat on Demand on" : "Heat on Demand off" }
                : nil
            let boostOrHeating = boostMinutes > 0 ? "Boost · \(boostMinutes) min · \(heatingText)" : heatingText
            if let heatOnDemandText {
                return "\(boostOrHeating) · \(heatOnDemandText)"
            }
            return boostOrHeating
        }

        if let mode = device.state[.hotWaterMode]?.stringValue {
            switch mode {
            case HotWaterMode.manual.rawValue: return "Hot water On"
            case HotWaterMode.off.rawValue: return "Hot water Off"
            case HotWaterMode.schedule.rawValue: return "Hot water Schedule"
            default: return "Hot water state unknown"
            }
        }
        if let cameraLight = device.state[.cameraLightOn]?.boolValue {
            return cameraLight ? "Camera light On" : "Camera light Off"
        }
        // Ring reports these while the camera stays online, so say why media is
        // missing instead of implying the camera is offline.
        if device.metadata["ring.batteryAlert"] == "lowest" {
            return "Battery empty · charge camera"
        }
        if device.metadata["ring.snapshotsBlocked"] == "true" {
            return "Online · snapshots off in Ring"
        }
        if let siren = device.state[.sirenActive]?.boolValue {
            return siren ? "Siren active" : "Siren Off"
        }
        if let motion = device.state[.motionDetected]?.boolValue {
            return motion ? "Motion detected" : "No motion"
        }
        if let contactOpen = device.state[.contactOpen]?.boolValue {
            return contactOpen ? "Open" : "Closed"
        }
        if let temperature = device.state[.temperatureCelsius]?.doubleValue {
            return formatCelsius(temperature)
        }
        if let humidity = device.state[.humidityPercent]?.intValue {
            return "\(humidity)% humidity"
        }
        if let watts = device.state[.energyWatts]?.doubleValue {
            return formatWatts(watts)
        }
        if let battery = device.state[.batteryPercent]?.intValue {
            return "Battery \(battery)%"
        }
        if device.supports(.camera) {
            return device.connectivity == .online ? "Online" : "No recent status"
        }
        return "State unknown"
    }

    static func formatCelsius(_ value: Double) -> String {
        String(format: "%.1f°C", locale: Locale.current, value)
    }

    static func formatWatts(_ value: Double) -> String {
        if abs(value) >= 100 {
            return String(format: "%.0f W", locale: Locale.current, value)
        }
        return String(format: "%.1f W", locale: Locale.current, value)
    }

    private static func primarySymbolSpec(for device: Device) -> SymbolSpec {
        if isLightCapable(device) { return SymbolCatalog.lightPresence }
        if device.supports(.thermostat) { return SymbolCatalog.spec(for: .thermostat) }
        if device.supports(.hotWater) { return SymbolCatalog.spec(for: .hotWater) }
        if device.supports(.camera) { return SymbolCatalog.spec(for: .camera) }
        if device.supports(.motionSensor) || device.supports(.motionEvents) {
            return SymbolCatalog.spec(for: .motionSensor)
        }
        if device.supports(.dingEvents) { return SymbolCatalog.spec(for: .dingEvents) }
        if device.supports(.contactSensor) { return SymbolCatalog.spec(for: .contactSensor) }
        if device.supports(.temperatureSensor) { return SymbolCatalog.spec(for: .temperatureSensor) }
        if device.supports(.humiditySensor) { return SymbolCatalog.spec(for: .humiditySensor) }
        if device.supports(.power) { return SymbolCatalog.spec(for: .power) }
        if device.supports(.energyMetering) { return SymbolCatalog.spec(for: .energyMetering) }
        if device.supports(.battery) { return SymbolCatalog.spec(for: .battery) }
        if device.supports(.connectivity) { return SymbolCatalog.spec(for: .connectivity) }
        return SymbolCatalog.status.unknownFallback
    }

    private static func accentCategory(for device: Device, availability: ShellDeviceAvailability) -> ShellAccentCategory {
        guard availability == .current else { return .neutral }
        if isLightCapable(device) { return .lights }
        if device.state[.heatingAction]?.stringValue == HeatingAction.heating.rawValue {
            return .climateHeating
        }
        if isSecurityRelevant(device) { return .securityCamera }
        if device.supports(.power) || device.supports(.energyMetering) { return .plugs }
        return .neutral
    }

    /// Light identity. Capability-driven first, then known light identity so a
    /// bulb or strip never falls back to tap-to-toggle just because a snapshot
    /// has not yet reported its brightness/colour component. P100 plugs return
    /// false and remain the only tap-to-toggle body on the dashboard.
    static func isLightCapable(_ device: Device) -> Bool {
        if device.supports(.brightness) || device.supports(.colorHSV)
            || device.supports(.colorTemperature) || device.supports(.lightEffect) {
            return true
        }
        let productType = (device.metadata["tapo.deviceType"]
            ?? device.metadata["hive.productType"]
            ?? "").uppercased()
        switch productType {
        case "SMART.TAPOPLUG", "SMART.KASAPLUG":
            // Plugs (including P100) are power-only toggles, never lights.
            return false
        case "SMART.TAPOBULB", "WARMWHITELIGHT", "COLOURLIGHT", "TUNABLEWHITE", "DIMMABLELIGHT":
            return true
        default:
            break
        }
        let model = (device.model ?? "").uppercased()
        return model.hasPrefix("L530") || model.hasPrefix("L510")
            || model.hasPrefix("L535") || model.hasPrefix("L900")
    }

    private static func isSecurityRelevant(_ device: Device) -> Bool {
        device.supports(.camera) || device.supports(.motionSensor) || device.supports(.motionEvents)
            || device.supports(.dingEvents) || device.supports(.contactSensor)
            || device.supports(.siren) || device.supports(.cameraLight)
    }

    private static func commandErrorPresentation(for error: CommandErrorState, deviceName: String) -> CommandErrorPresentation {
        let canRetry = error.action != .adjustCommand
        switch error.kind {
        case .unsupportedCapability:
            return CommandErrorPresentation(
                title: "Control unavailable",
                message: "\(deviceName) doesn’t support that power change.",
                canRetry: false
            )
        case .invalidValue:
            return CommandErrorPresentation(
                title: "Command not valid",
                message: "That power change isn’t valid for \(deviceName).",
                canRetry: false
            )
        case .deviceUnavailable:
            return CommandErrorPresentation(
                title: "Device unavailable",
                message: "\(deviceName) is unavailable. Check the device or integration, then try again.",
                canRetry: canRetry
            )
        case .rejected:
            return CommandErrorPresentation(
                title: "Command rejected",
                message: "\(deviceName) rejected the power change. Check the device or integration, then try again.",
                canRetry: canRetry
            )
        case .failed:
            return CommandErrorPresentation(
                title: "Command failed",
                message: "Couldn’t \(powerActionPhrase(error.command)) \(deviceName). Try again.",
                canRetry: canRetry
            )
        case .timedOut:
            return CommandErrorPresentation(
                title: "Not confirmed",
                message: "HOMEos couldn’t confirm the power change for \(deviceName). Check the device, then try again.",
                canRetry: canRetry
            )
        }
    }

    private static func powerActionPhrase(_ command: DeviceCommand) -> String {
        if case .setPower(let isOn) = command {
            return isOn ? "turn on" : "turn off"
        }
        return "change"
    }

    // MARK: Activity copy normalization

    /// The reusable activity mapper deliberately renders immutable row copy;
    /// the shell is therefore responsible for turning backend event structure
    /// into user-facing text before mapping. In particular, raw adapter health
    /// summaries contain implementation identifiers such as `ring.main`, and
    /// diagnostic payloads are advanced UI data rather than normal activity copy.
    private static func activityEventsForPresentation(snapshot: ShellSnapshot) -> [HomeEvent] {
        snapshot.recentActivity.map { event in
            var copy = event
            copy.summary = activitySummary(event: event, snapshot: snapshot)
            return copy
        }
    }

    private static func activitySummary(event: HomeEvent, snapshot: ShellSnapshot) -> String {
        func deviceName() -> String? {
            guard let deviceID = event.deviceID else { return nil }
            return snapshot.devices.first { $0.id == deviceID }?.name
        }
        func integrationName() -> String {
            guard let integrationID = event.integrationID else { return "Integration" }
            if let integration = snapshot.integrations.first(where: { $0.id == integrationID }) {
                return integration.displayName
            }
            switch integrationID.rawValue {
            case "tapo.main": return "Tapo"
            case "hive.main": return "Hive"
            case "ring.main": return "Ring"
            default: return "Integration"
            }
        }

        switch event.kind {
        case .adapterHealthChanged:
            let state = event.payload["state"]?.stringValue
                .flatMap(AdapterHealthState.init(rawValue:))
            if let state {
                switch state {
                case .notConfigured: return "\(integrationName()) is not set up."
                case .authenticating: return "\(integrationName()) is signing in."
                case .needsAuthentication: return "\(integrationName()) needs sign-in."
                case .ready: return "\(integrationName()) is ready."
                case .degraded: return "\(integrationName()) is degraded."
                case .offline: return "\(integrationName()) is offline."
                case .unsupported: return "\(integrationName()) is unsupported."
                }
            }
            return "\(integrationName()) health changed."
        case .commandAccepted:
            if let name = deviceName() {
                return "Command sent for \(name)."
            }
            return "Command sent."
        case .commandCompleted:
            if let name = deviceName() {
                return "Command completed for \(name)."
            }
            return "Command completed."
        case .commandFailed:
            if let name = deviceName() {
                return "A command for \(name) did not complete. Retry from the device tile or check Diagnostics."
            }
            return "A command did not complete. Retry from the device tile or check Diagnostics."
        case .ringMotion:
            if let name = deviceName() {
                return "Motion detected by \(name)."
            }
            return "Ring motion detected."
        case .ringDing:
            if let name = deviceName() {
                return "Doorbell pressed at \(name)."
            }
            return "Ring doorbell pressed."
        case .diagnostic:
            return "Diagnostic information was recorded. Technical detail is in Diagnostics."
        default:
            // Integration, room and device user-visible names are already safe
            // entity copy. AI confirmation summaries are user/proposal summaries
            // rather than raw adapter errors.
            return event.summary
        }
    }

    // MARK: Detail factory

    static func makeDetailPresentation(
        device: Device,
        snapshot: ShellSnapshot
    ) -> ShellDeviceDetailPresentation {
        let integration = snapshot.integrations.first { $0.id == device.integrationID }
        let failure = detailCommandFailure(device: device, snapshot: snapshot)
        let pending = detailPendingCommand(device: device, snapshot: snapshot)
        let executionState: DeviceDetailExecutionState
        if let pending {
            // The reusable detail contract is deliberately singular. When an
            // external/AI path somehow has more than one pending control for a
            // device, the oldest deterministic request is represented and the
            // controls remain conservatively disabled rather than competing
            // with unconfirmed backend work.
            executionState = DeviceDetailExecutionState(
                isExecuting: true,
                pendingCommand: pending.command
            )
        } else {
            executionState = DeviceDetailExecutionState(
                isExecuting: false,
                failureCopy: failure?.copy,
                failureCapability: failure?.error.command.capabilityKind
            )
        }

        return ShellDeviceDetailPresentation(
            device: device,
            roomName: device.roomID.flatMap { roomID in
                snapshot.rooms.first { $0.id == roomID }?.name
            },
            integrationKind: integration?.kind ?? DeviceDetailPresentation.resolvedIntegrationKind(device: device, explicit: nil),
            events: detailEvents(for: device, snapshot: snapshot),
            executionState: executionState,
            commandFailure: failure,
            isFavourite: snapshot.favouriteDeviceIDs.contains(device.id),
            sampleNotice: snapshot.mode.isReadOnlySample ? "Sample device data is read-only in this shell build." : nil,
            now: snapshot.generatedAt,
            availability: DeviceAvailability.resolve(
                device: device,
                adapterHealth: snapshot.adapterHealth[device.integrationID]
            ),
            availableRooms: snapshot.rooms
        )
    }

    private static func detailEvents(for device: Device, snapshot: ShellSnapshot) -> [DeviceDetailEvent] {
        snapshot.recentActivity.compactMap { event in
            guard event.deviceID == device.id else { return nil }
            let kind: DeviceDetailEvent.Kind
            switch event.kind {
            case .ringMotion:
                kind = .motion
            case .ringDing:
                kind = .ding
            default:
                return nil
            }
            return DeviceDetailEvent(
                id: event.id.uuidString,
                kind: kind,
                occurredAt: event.occurredAt,
                summary: event.summary
            )
        }
    }

    private static func detailPendingCommand(device: Device, snapshot: ShellSnapshot) -> PendingCommand? {
        snapshot.pendingCommands.values
            .filter { $0.deviceID == device.id }
            .sorted { lhs, rhs in
                if lhs.startedAt != rhs.startedAt {
                    return lhs.startedAt < rhs.startedAt
                }
                let lhsOrder = detailControlOrder(lhs.control)
                let rhsOrder = detailControlOrder(rhs.control)
                if lhsOrder != rhsOrder { return lhsOrder < rhsOrder }
                return lhs.id.uuidString < rhs.id.uuidString
            }
            .first
    }

    private static func detailCommandFailure(
        device: Device,
        snapshot: ShellSnapshot
    ) -> ShellDeviceCommandFailurePresentation? {
        snapshot.commandErrors.values
            .filter { $0.deviceID == device.id }
            .sorted { lhs, rhs in
                if lhs.occurredAt != rhs.occurredAt {
                    return lhs.occurredAt > rhs.occurredAt
                }
                let lhsOrder = detailControlOrder(lhs.control)
                let rhsOrder = detailControlOrder(rhs.control)
                if lhsOrder != rhsOrder { return lhsOrder < rhsOrder }
                return lhs.id.uuidString < rhs.id.uuidString
            }
            .first
            .map { error in
                ShellDeviceCommandFailurePresentation(
                    error: error,
                    copy: detailFailureCopy(for: error, device: device),
                    canRetry: error.action != .adjustCommand
                )
            }
    }

    private static func detailControlOrder(_ kind: CapabilityKind) -> Int {
        DeviceDetailSectionPlanner.sectionOrder.firstIndex(of: kind) ?? DeviceDetailSectionPlanner.sectionOrder.count
    }

    /// Shell-owned failure copy derived only from the structured failure kind,
    /// recovery action and canonical command/device copy. `CommandErrorState.detail`
    /// is diagnostic data and is deliberately never interpolated here.
    static func detailFailureCopy(for error: CommandErrorState, device: Device) -> String {
        let proposal = DeviceCommandProposalFactory.make(device: device, command: error.command)
        let exactRequest = proposal.summary
        switch error.kind {
        case .unsupportedCapability:
            return "\(device.name) doesn’t support “\(exactRequest)”. Nothing was sent."
        case .invalidValue:
            return "“\(exactRequest)” isn’t valid for \(device.name). Nothing was sent."
        case .deviceUnavailable:
            return "\(device.name) is unavailable. Check the device or integration, then try “\(exactRequest)” again."
        case .rejected:
            return "\(device.name) rejected “\(exactRequest)”. Check the device or integration before trying again."
        case .failed:
            return "Couldn’t complete “\(exactRequest)”. Try again."
        case .timedOut:
            return "HOMEos couldn’t confirm “\(exactRequest)”. Check the device state before trying again."
        }
    }

    /// Converts the static sample integration snapshot into the reusable list
    /// shape while removing every write capability. Diagnostics is separately
    /// labelled as the real runtime in sample-mode chrome; these rows never
    /// pretend that sign-in, refresh, sign-out or removal writes can occur.
    static func makeReadOnlyIntegrationListState(snapshot: ShellSnapshot) -> IntegrationListViewState {
        var state = IntegrationPresentationFactory.listViewState(
            integrations: snapshot.integrations,
            healthByID: snapshot.adapterHealth
        )
        state.availableKinds = []
        state.rows = state.rows.map { row in
            var readOnlyRow = row
            readOnlyRow.actionAvailability = IntegrationActionAvailability(
                canRefresh: false,
                refreshDisabledReason: "Sample integration data is read-only. Sign-in, refresh and removal are unavailable here.",
                canSignIn: false,
                canSignOut: false,
                canRemove: false
            )
            return readOnlyRow
        }
        return state
    }

    // MARK: Summary capsules

    static func makeSummaryCapsules(snapshot: ShellSnapshot) -> [SummaryCapsulePresentation] {
        [
            climateCapsule(snapshot: snapshot),
            lightsCapsule(snapshot: snapshot),
            securityCapsule(snapshot: snapshot),
            integrationsCapsule(snapshot: snapshot)
        ]
    }

    private static func devices(with predicate: (Device) -> Bool, in snapshot: ShellSnapshot) -> [Device] {
        snapshot.devices.filter(predicate)
    }

    private static func attentionCount(for devices: [Device], snapshot: ShellSnapshot) -> Int {
        devices.filter { device in
            ShellDeviceAvailability.resolve(device: device, adapterHealth: snapshot.adapterHealth[device.integrationID]) != .current
        }.count
    }

    private static func attentionDetail(attention: Int) -> String? {
        guard attention > 0 else { return nil }
        return attention == 1 ? "1 not up to date" : "\(attention) not up to date"
    }

    private static func climateCapsule(snapshot: ShellSnapshot) -> SummaryCapsulePresentation {
        let climateDevices = devices(with: {
            $0.supports(.thermostat) || $0.supports(.hotWater) || $0.supports(.heatingBoost)
                || $0.supports(.heatOnDemand) || $0.supports(.temperatureSensor) || $0.supports(.humiditySensor)
        }, in: snapshot)
        let active = climateDevices.filter { device in
            guard ShellDeviceAvailability.resolve(device: device, adapterHealth: snapshot.adapterHealth[device.integrationID]) == .current else {
                return false
            }
            // Active heating is the reported heating action only; Heat on
            // Demand is a separate setting, not an active-heating count.
            return device.state[.heatingAction]?.stringValue == HeatingAction.heating.rawValue
                || device.state[.hotWaterMode]?.stringValue == HotWaterMode.manual.rawValue
        }.count
        let attention = attentionCount(for: climateDevices, snapshot: snapshot)

        let value: String
        if climateDevices.isEmpty {
            value = "No climate devices"
        } else if active == 0 {
            value = "No active heating"
        } else {
            value = active == 1 ? "1 heating active" : "\(active) heating active"
        }
        var detail = climateDevices.isEmpty ? nil : countText(climateDevices.count)
        if let attentionText = attentionDetail(attention: attention) {
            detail = [detail, attentionText].compactMap { $0 }.joined(separator: " · ")
        }
        return SummaryCapsulePresentation(
            kind: .climate,
            title: "Climate",
            valueText: value,
            detailText: detail,
            systemImageName: SymbolCatalog.spec(for: .thermostat).activeName,
            tone: attention > 0 ? .warning : (active > 0 ? .success : .neutral)
        )
    }

    private static func lightsCapsule(snapshot: ShellSnapshot) -> SummaryCapsulePresentation {
        let lightDevices = devices(with: isLightCapable, in: snapshot)
        let onDevices = lightDevices.filter { device in
            ShellDeviceAvailability.resolve(device: device, adapterHealth: snapshot.adapterHealth[device.integrationID]) == .current
                && device.state[.power]?.boolValue == true
        }
        let attention = attentionCount(for: lightDevices, snapshot: snapshot)
        let value = lightDevices.isEmpty
            ? "No light-capable devices"
            : "\(onDevices.count) of \(lightDevices.count) on"
        var detail = lightDevices.isEmpty ? "Plugs are not counted as lights." : nil
        if let attentionText = attentionDetail(attention: attention) {
            detail = [detail, attentionText].compactMap { $0 }.joined(separator: " · ")
        }
        return SummaryCapsulePresentation(
            kind: .lights,
            title: "Lights",
            valueText: value,
            detailText: detail,
            systemImageName: SymbolCatalog.lightPresence.activeName,
            tone: attention > 0 ? .warning : (onDevices.isEmpty ? .neutral : .success)
        )
    }

    private static func securityCapsule(snapshot: ShellSnapshot) -> SummaryCapsulePresentation {
        let securityDevices = devices(with: isSecurityRelevant, in: snapshot)

        // Persistent attention state is only meaningful for devices that expose
        // a persistent security sensor/actuator capability or actually publish
        // one of the attention keys. Ring motion/ding *history* capability is
        // deliberately not treated as a persistent state contract: without a
        // fresh state reading we must neither invent attention nor claim that
        // no attention can exist.
        let attentionDevices = securityDevices.filter {
            $0.supports(.motionSensor)
                || $0.supports(.contactSensor)
                || $0.supports(.siren)
                || hasSecurityAttentionEvidence($0)
        }
        // Camera/security device unavailability is attention even when that
        // device has no persistent motion/contact/siren reading. Persistent
        // attention unknowns are computed separately only for devices whose
        // capability contract says such a reading should exist.
        let unavailableCount = securityDevices.filter {
            !hasUsableCurrentState($0, snapshot: snapshot)
        }.count
        let currentDevices = attentionDevices.filter {
            hasUsableCurrentState($0, snapshot: snapshot)
        }
        let evidencedDevices = currentDevices.filter(hasSecurityAttentionEvidence)
        let unknownCount = currentDevices.count - evidencedDevices.count

        let sirenCount = evidencedDevices.filter {
            $0.state[.sirenActive]?.boolValue == true
        }.count
        let motionCount = evidencedDevices.filter {
            $0.state[.motionDetected]?.boolValue == true
        }.count
        let openContactCount = evidencedDevices.filter {
            $0.state[.contactOpen]?.boolValue == true
        }.count

        var attentionParts: [String] = []
        if sirenCount > 0 {
            attentionParts.append(countText(sirenCount, singular: "siren active", plural: "sirens active"))
        }
        if motionCount > 0 {
            attentionParts.append(countText(motionCount, singular: "device reporting motion", plural: "devices reporting motion"))
        }
        if openContactCount > 0 {
            attentionParts.append(countText(openContactCount, singular: "contact open", plural: "contacts open"))
        }

        var uncertaintyParts: [String] = []
        if unavailableCount > 0 {
            uncertaintyParts.append(countText(unavailableCount, singular: "unavailable", plural: "unavailable"))
        }
        if unknownCount > 0 {
            uncertaintyParts.append(countText(unknownCount, singular: "state unknown", plural: "states unknown"))
        }
        if let degradedUncertainty = degradedSecurityUncertaintyText(
            securityDevices: securityDevices,
            adapterHealth: snapshot.adapterHealth
        ) {
            uncertaintyParts.append(degradedUncertainty)
        }

        let value: String
        if securityDevices.isEmpty {
            value = "No security devices"
        } else if !attentionParts.isEmpty {
            var attentionValue = attentionParts.joined(separator: " · ")
            if !uncertaintyParts.isEmpty {
                attentionValue += " · \(uncertaintyParts.joined(separator: " · "))"
            }
            value = attentionValue
        } else if !uncertaintyParts.isEmpty {
            value = uncertaintyParts.joined(separator: " · ")
        } else {
            // “Reported” is deliberate evidence wording. It avoids turning the
            // absence of a persistent attention key into an impossible promise
            // that no security-relevant event could have occurred elsewhere.
            value = "Nothing to report"
        }

        return SummaryCapsulePresentation(
            kind: .securityCamera,
            title: "Security",
            valueText: value,
            detailText: securityDevices.isEmpty ? nil : countText(securityDevices.count),
            systemImageName: SymbolCatalog.spec(for: .camera).activeName,
            tone: securityDevices.isEmpty
                ? .neutral
                : (sirenCount > 0 ? .critical : (!attentionParts.isEmpty || !uncertaintyParts.isEmpty ? .warning : .neutral))
        )
    }

    private static func hasSecurityAttentionEvidence(_ device: Device) -> Bool {
        device.state[.sirenActive]?.boolValue != nil
            || device.state[.motionDetected]?.boolValue != nil
            || device.state[.contactOpen]?.boolValue != nil
    }

    /// Whether a snapshot may be treated as current for aggregate security
    /// counts. Offline/unknown/stale/unreachable states and blocking
    /// integration health never become current merely because they contain a
    /// cached last-known value. Degraded health remains usable for the
    /// unaffected persistent state that the device actually publishes.
    private static func hasUsableCurrentState(_ device: Device, snapshot: ShellSnapshot) -> Bool {
        ShellDeviceAvailability.resolve(
            device: device,
            adapterHealth: snapshot.adapterHealth[device.integrationID]
        ) == .current
    }

    /// Structured security uncertainty surfaced by degraded adapters. This is
    /// deliberately capability-based rather than message parsing: Ring event
    /// history degradation must not be hidden just because no persistent
    /// motion state exists on the device snapshot.
    private static func degradedSecurityUncertaintyText(
        securityDevices: [Device],
        adapterHealth: [IntegrationID: AdapterHealth]
    ) -> String? {
        var eventHistoryUncertain = false
        var persistentSecurityStateUncertain = false
        for device in securityDevices {
            guard let health = adapterHealth[device.integrationID],
                  health.state == .degraded else {
                continue
            }
            let affected = Set(health.affectedCapabilities)
            if !affected.isDisjoint(with: [.motionEvents, .dingEvents]) {
                eventHistoryUncertain = true
            }
            if !affected.isDisjoint(with: [.motionSensor, .contactSensor, .siren]) {
                persistentSecurityStateUncertain = true
            }
        }

        if persistentSecurityStateUncertain && eventHistoryUncertain {
            return "Security state and event history uncertain"
        }
        if persistentSecurityStateUncertain {
            return "Security state uncertain"
        }
        if eventHistoryUncertain {
            return "History may lag"
        }
        return nil
    }

    private static func integrationsCapsule(snapshot: ShellSnapshot) -> SummaryCapsulePresentation {
        // Instance-less adapter-health entries can exist while persistence is
        // still catching up. They are authoritative health signals and must not
        // vanish from the summary merely because no integration instance row is
        // available yet.
        let healthValues: [AdapterHealth]
        if snapshot.integrations.isEmpty {
            healthValues = Array(snapshot.adapterHealth.values)
        } else {
            healthValues = snapshot.integrations.map { integration in
                snapshot.adapterHealth[integration.id] ?? integration.health
            }
        }
        if healthValues.isEmpty {
            return SummaryCapsulePresentation(
                kind: .integrations,
                title: "Integrations",
                valueText: "None set up",
                detailText: "Open Integrations to sign in.",
                systemImageName: SymbolCatalog.status.add.activeName,
                tone: .neutral
            )
        }

        let needsAuthentication = healthValues.filter { $0.state == .needsAuthentication }.count
        let offline = healthValues.filter { $0.state == .offline }.count
        let degraded = healthValues.filter { $0.state == .degraded }.count
        let notConfigured = healthValues.filter { $0.state == .notConfigured }.count
        let unsupported = healthValues.filter { $0.state == .unsupported }.count
        let authenticating = healthValues.filter { $0.state == .authenticating }.count
        let blockingCount = needsAuthentication + offline + unsupported + notConfigured
        let degradedHealths = healthValues.filter { $0.state == .degraded }

        let value: String
        let detail: String?
        let symbol: SymbolSpec
        let tone: SummaryTone
        if blockingCount > 0 {
            var composedValue: String
            if degraded > 0 {
                // A hard failure must not hide a concurrently degraded
                // integration. Mixed blocking states use the owner-reviewed
                // aggregate attention count rather than an overlong primary
                // headline, while structured degraded-capability uncertainty
                // remains visible. The capsule is allowed to wrap rather than
                // compressing critical truth away.
                composedValue = countText(blockingCount, singular: "needs attention", plural: "need attention")
                composedValue += " · \(countText(degraded, singular: "degraded", plural: "degraded"))"
                if let uncertainty = degradedUncertaintyText(healths: degradedHealths) {
                    composedValue += " · \(uncertainty)"
                }
            } else if needsAuthentication == blockingCount {
                // Preserve the more specific existing copy when every blocking
                // integration is in the same state and there is no degraded
                // health state to compose.
                composedValue = countText(needsAuthentication, singular: "sign-in needed", plural: "sign-ins needed")
            } else if offline == blockingCount {
                composedValue = countText(offline, singular: "offline", plural: "offline")
            } else if unsupported == blockingCount {
                composedValue = countText(unsupported, singular: "unsupported", plural: "unsupported")
            } else if notConfigured == blockingCount {
                composedValue = countText(notConfigured, singular: "not set up", plural: "not set up")
            } else {
                composedValue = countText(blockingCount, singular: "needs attention", plural: "need attention")
            }
            value = composedValue

            // Keep the existing state-specific explanatory copy for the most
            // action-relevant blocking state.
            if needsAuthentication > 0 {
                detail = "User action required."
                symbol = SymbolCatalog.status.authenticationRequired
                tone = .critical
            } else if offline > 0 {
                detail = "Cached device state may remain."
                symbol = SymbolCatalog.status.connectivityOffline
                tone = .warning
            } else if unsupported > 0 {
                detail = "Unsupported integrations cannot control devices."
                symbol = SymbolCatalog.status.criticalUnsupported
                tone = .critical
            } else {
                detail = "Open Integrations to continue."
                symbol = SymbolCatalog.status.add
                tone = degraded > 0 ? .warning : .neutral
            }
        } else if degraded > 0 {
            var composedValue = countText(degraded, singular: "degraded", plural: "degraded")
            let uncertainty = degradedUncertaintyText(healths: degradedHealths)
            if let uncertainty {
                composedValue += " · \(uncertainty)"
            }
            value = composedValue
            detail = uncertainty == nil ? "Some features are limited." : nil
            symbol = SymbolCatalog.status.warningDegraded
            tone = .warning
        } else if authenticating > 0 {
            value = "Signing in…"
            detail = "Authentication is in progress."
            symbol = SymbolCatalog.status.authenticationRequired
            tone = .neutral
        } else {
            value = healthValues.count == 1 ? "1 ready" : "\(healthValues.count) ready"
            detail = "Ready integrations do not prove every device is online."
            symbol = SymbolCatalog.status.readySuccess
            tone = .success
        }
        return SummaryCapsulePresentation(
            kind: .integrations,
            title: "Integrations",
            valueText: value,
            detailText: detail,
            systemImageName: symbol.activeName,
            tone: tone
        )
    }

    /// Compact structured uncertainty text for degraded integrations. This
    /// deliberately uses `affectedCapabilities` rather than copying adapter
    /// messages into normal UI: backend messages can contain implementation
    /// detail, while the capability list is stable product meaning. The names
    /// intentionally adapt, rather than reuse verbatim, the title-case row
    /// labels in `IntegrationHealthCopyMapper.displayName` so the capsule keeps
    /// the owner-reviewed lowercase sentence fragments.
    private static func degradedUncertaintyText(healths: [AdapterHealth]) -> String? {
        var orderedCapabilities: [CapabilityKind] = []
        for capability in CapabilityKind.allCases {
            if healths.contains(where: { $0.affectedCapabilities.contains(capability) }) {
                orderedCapabilities.append(capability)
            }
        }
        guard !orderedCapabilities.isEmpty else { return nil }

        // Ring motion and ding history are one product concept. Collapse them
        // even when another degraded capability (for example camera media in
        // Ring's native no-live-view baseline) is present, while preserving a
        // partially degraded single event stream as its precise capability.
        let hasCompleteEventHistoryDegradation = orderedCapabilities.contains(.motionEvents)
            && orderedCapabilities.contains(.dingEvents)
        var names: [String] = []
        for capability in orderedCapabilities {
            if hasCompleteEventHistoryDegradation {
                if capability == .motionEvents {
                    names.append("event history")
                    continue
                }
                if capability == .dingEvents {
                    continue
                }
            }
            names.append(capabilityUncertaintyName(capability))
        }

        guard let first = names.first else { return nil }
        if names.count == 1 {
            return "\(first) uncertain"
        }
        if names.count == 2 {
            return "\(names[0]) and \(names[1]) uncertain"
        }
        let leading = names.dropLast().joined(separator: ", ")
        return "\(leading) and \(names[names.count - 1]) uncertain"
    }

    private static func capabilityUncertaintyName(_ capability: CapabilityKind) -> String {
        switch capability {
        case .power: return "power state"
        case .brightness: return "brightness"
        case .colorHSV: return "colour"
        case .colorTemperature: return "colour temperature"
        case .lightEffect: return "light effects"
        case .thermostat: return "thermostat state"
        case .heatingBoost: return "heating boost"
        case .heatOnDemand: return "Heat on Demand"
        case .hotWater: return "hot water"
        case .camera: return "camera media"
        case .motionSensor: return "motion sensing"
        case .temperatureSensor: return "temperature readings"
        case .humiditySensor: return "humidity readings"
        case .motionEvents: return "motion history"
        case .dingEvents: return "doorbell history"
        case .battery: return "battery readings"
        case .connectivity: return "connectivity"
        case .energyMetering: return "energy readings"
        case .contactSensor: return "contact state"
        case .cameraLight: return "camera light"
        case .siren: return "siren state"
        case .deviceSchedule: return "schedules"
        case .countdownTimer: return "timers"
        case .awayMode: return "away mode"
        }
    }

    private static func countText(_ count: Int, singular: String, plural: String) -> String {
        // The count is always explicit, so invariant English participles such
        // as “degraded” remain truthful. Nouns use their plural.
        count == 1 ? "1 \(singular)" : "\(count) \(plural)"
    }

}
