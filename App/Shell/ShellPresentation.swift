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

enum ShellDeviceAvailability: String, Equatable, Sendable {
    case unsupported
    case offline
    case stale
    case unknown
    case current

    static func resolve(device: Device, adapterHealth: AdapterHealth?) -> ShellDeviceAvailability {
        if adapterHealth?.state == .unsupported {
            return .unsupported
        }
        if let adapterHealth {
            switch adapterHealth.state {
            case .notConfigured, .needsAuthentication, .offline:
                return .offline
            case .unsupported, .authenticating, .ready, .degraded:
                break
            }
        }
        if device.connectivity == .offline || !device.state.isReachable {
            return .offline
        }
        if device.state.isStale {
            return .stale
        }
        if device.connectivity == .unknown {
            return .unknown
        }
        return .current
    }
}

enum TileDetailOpenReason: String, Equatable, Sendable {
    case noWritablePower
    case powerUnavailable
    case readOnlySample
    case pendingCommand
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
    var explicitID: String

    var id: String { explicitID }
}

struct DashboardPresentation: Equatable {
    var capsules: [SummaryCapsulePresentation]
    var favourites: DeviceSectionPresentation
    var rooms: [DeviceSectionPresentation]
    var emptyText: String?
    var sampleNotice: String?
}

// MARK: - Detail presentation

struct CapabilityRowPresentation: Identifiable, Equatable {
    var kind: CapabilityKind
    var title: String
    var valueText: String?
    var symbolName: String

    var id: CapabilityKind { kind }
}

struct DetailPowerControlPresentation: Equatable {
    var command: DeviceCommand
    var title: String
    var isEnabled: Bool
    var disabledExplanation: String?
}

struct ShellDeviceDetailPresentation: Identifiable, Equatable {
    var tile: DeviceTilePresentation
    /// Optional genuinely primary reading (currently a confirmed current
    /// temperature). It is nil when no such reading exists or when state is
    /// not current enough to deserve large-title prominence.
    var primaryValueText: String?
    var capabilityRows: [CapabilityRowPresentation]
    var availabilityExplanation: String
    var lastUpdatedText: String
    var integrationTitle: String
    var integrationHealthText: String
    var powerControl: DetailPowerControlPresentation?
    var favouriteButtonTitle: String
    var favouriteFootnote: String
    var sampleNotice: String?

    var id: DeviceID { tile.id }
}

// MARK: - Activity and integration presentation

struct ShellActivityRowPresentation: Identifiable, Equatable {
    var eventID: UUID
    var kindTitle: String
    var summary: String
    var timestampText: String
    var symbolName: String
    var tone: SummaryTone

    var id: UUID { eventID }
}

struct IntegrationRowPresentation: Identifiable, Equatable {
    var kind: IntegrationKind
    var title: String
    var stateTitle: String
    var detailText: String
    var healthState: AdapterHealthState
    var isRefreshing: Bool
    var isConfigured: Bool
    var symbolName: String
    var tone: SummaryTone

    var id: String { kind.rawValue }
}

// MARK: - Complete shell presentation

struct ShellPresentation: Equatable {
    var mode: ShellDataMode
    var generatedAt: Date
    var sidebarRooms: [SidebarRoomPresentation]
    var dashboard: DashboardPresentation
    var favourites: DeviceSectionPresentation
    var activityRows: [ShellActivityRowPresentation]
    var activityEmptyText: String
    var activityFooterText: String
    var integrations: [IntegrationRowPresentation]
    var detailsByDeviceID: [DeviceID: ShellDeviceDetailPresentation]
}

// MARK: - Formatting

enum ShellTimeFormatter {
    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter
    }()

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter
    }()

    /// Coarse, static timestamp text. It is computed when a snapshot is
    /// rebuilt; rows do not own timers or continuously updating relative text.
    static func coarseTimestamp(for date: Date, now: Date) -> String {
        let interval = max(0, now.timeIntervalSince(date))
        if interval < 45 { return "just now" }
        if interval < 90 { return "1 min ago" }

        let minutes = Int((interval / 60).rounded())
        if minutes < 60 { return "\(minutes) min ago" }
        if interval < 90 * 60 { return "1 hr ago" }

        let hours = Int((interval / 3_600).rounded())
        if hours < 24 { return "\(hours) hr ago" }
        if interval < 36 * 3_600 { return "yesterday" }
        return dateFormatter.string(from: date)
    }

    static func timeOfDay(for date: Date) -> String {
        timeFormatter.string(from: date)
    }
}

// MARK: - Presentation factory

enum ShellPresentationFactory {
    static func makePresentation(snapshot: ShellSnapshot) -> ShellPresentation {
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

        let details = Dictionary(uniqueKeysWithValues: snapshot.devices.compactMap { device -> (DeviceID, ShellDeviceDetailPresentation)? in
            guard let tile = tilesByID[device.id] else { return nil }
            return (device.id, makeDetailPresentation(device: device, tile: tile, snapshot: snapshot))
        })

        return ShellPresentation(
            mode: snapshot.mode,
            generatedAt: snapshot.generatedAt,
            sidebarRooms: sidebarRooms,
            dashboard: DashboardPresentation(
                capsules: makeSummaryCapsules(snapshot: snapshot),
                favourites: favouriteSection,
                rooms: roomSections,
                emptyText: dashboardEmptyText(snapshot: snapshot),
                sampleNotice: snapshot.mode.isReadOnlySample ? sampleModeNotice : nil
            ),
            favourites: favouriteSection,
            activityRows: makeActivityRows(snapshot: snapshot),
            activityEmptyText: "No activity yet. Commands, integration changes and delayed Ring history will appear here when HOMEos records them.",
            activityFooterText: "Recent recorded activity. Periodically refreshed states and Ring history entries can be delayed; this list is not realtime.",
            integrations: makeIntegrationRows(snapshot: snapshot),
            detailsByDeviceID: details
        )
    }

    static let sampleModeNotice = "Sample data for layout validation. Tiles are read-only here; startup and Diagnostics still use the real HOMEos runtime."

    private static func countText(_ count: Int) -> String {
        count == 1 ? "1 device" : "\(count) devices"
    }

    private static func dashboardEmptyText(snapshot: ShellSnapshot) -> String? {
        guard snapshot.devices.isEmpty else { return nil }
        if snapshot.integrations.isEmpty {
            return "No devices yet. Sign in to an integration from Integrations or Diagnostics; HOMEos will only show capabilities the integration actually reports."
        }
        if snapshot.loadingState.isBusy {
            return "No devices are reported yet. HOMEos is checking configured integrations; cached or confirmed devices will appear here without claiming continuous realtime state."
        }
        return "No devices are currently reported by the configured integrations. Check integration health in Integrations or Diagnostics."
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

        return DeviceTilePresentation(
            device: device,
            roomName: roomName,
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
        return .power(.setPower(!confirmedPower))
    }

    private static func tileVisualState(
        device: Device,
        writablePower: Bool,
        availability: ShellDeviceAvailability,
        powerPresentation: DevicePowerPresentation
    ) -> TileVisualState {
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
        if device.state[.heatOnDemandEnabled]?.boolValue == true { return true }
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
            switch action {
            case HeatingAction.heating.rawValue:
                return temperatureText.map { "Heating · \($0)" } ?? "Heating"
            case HeatingAction.idle.rawValue:
                return temperatureText.map { "Idle · \($0)" } ?? "Idle"
            case HeatingAction.off.rawValue:
                return temperatureText.map { "Off · \($0)" } ?? "Off"
            default:
                if let temperatureText { return temperatureText }
                if let target = device.state[.targetTemperatureCelsius]?.doubleValue {
                    return "Target \(formatCelsius(target))"
                }
                return "State unknown"
            }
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
            return "Status only"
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
        if device.state[.heatingAction]?.stringValue == HeatingAction.heating.rawValue
            || device.state[.heatOnDemandEnabled]?.boolValue == true {
            return .climateHeating
        }
        if isSecurityRelevant(device) { return .securityCamera }
        if device.supports(.power) || device.supports(.energyMetering) { return .plugs }
        return .neutral
    }

    private static func isLightCapable(_ device: Device) -> Bool {
        device.supports(.brightness) || device.supports(.colorHSV)
            || device.supports(.colorTemperature) || device.supports(.lightEffect)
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

    // MARK: Detail factory

    private static func makeDetailPresentation(
        device: Device,
        tile: DeviceTilePresentation,
        snapshot: ShellSnapshot
    ) -> ShellDeviceDetailPresentation {
        let integration = snapshot.integrations.first { $0.id == device.integrationID }
        let health = snapshot.adapterHealth[device.integrationID] ?? integration?.health ?? .notConfigured
        let integrationTitle = integration?.displayName ?? device.integrationID.rawValue
        let powerControl = detailPowerControl(device: device, tile: tile, snapshot: snapshot)
        return ShellDeviceDetailPresentation(
            tile: tile,
            primaryValueText: detailPrimaryValueText(device: device, tile: tile),
            capabilityRows: capabilityRows(for: device),
            availabilityExplanation: availabilityExplanation(device: device, tile: tile, health: health),
            lastUpdatedText: lastUpdatedText(device: device, now: snapshot.generatedAt),
            integrationTitle: integrationTitle,
            integrationHealthText: integrationStateTitle(health.state),
            powerControl: powerControl,
            favouriteButtonTitle: tile.isFavourite ? "Remove favourite" : "Add favourite",
            favouriteFootnote: "Favourites are stored only in this app on this iPad. They do not sync to other devices.",
            sampleNotice: snapshot.mode.isReadOnlySample ? "Sample device data is read-only in this shell build." : nil
        )
    }

    private static func detailPrimaryValueText(device: Device, tile: DeviceTilePresentation) -> String? {
        guard tile.availability == .current,
              device.supports(.thermostat) || device.supports(.temperatureSensor),
              let temperature = device.state[.temperatureCelsius]?.doubleValue else {
            return nil
        }
        return formatCelsius(temperature)
    }

    private static func detailPowerControl(
        device: Device,
        tile: DeviceTilePresentation,
        snapshot: ShellSnapshot
    ) -> DetailPowerControlPresentation? {
        guard hasWritablePower(device) else { return nil }
        let currentPower = device.state[.power]?.boolValue ?? false
        let command = DeviceCommand.setPower(!currentPower)
        let title = tile.isPending
            ? TilePendingPresentation.pendingPowerLabel(turningOn: tile.pendingRequestedPower ?? !currentPower)
            : (currentPower ? "Turn off" : "Turn on")

        if case .power = tile.bodyAction {
            return DetailPowerControlPresentation(command: command, title: title, isEnabled: true, disabledExplanation: nil)
        }

        let explanation: String
        if tile.bodyAction == .detail(.pendingCommand) {
            explanation = "A power change is already being sent. The result is not confirmed yet."
        } else if snapshot.mode.isReadOnlySample {
            explanation = "Sample device data is read-only."
        } else {
            switch tile.availability {
            case .offline:
                explanation = "Power control is unavailable while the device or integration is offline."
            case .stale:
                explanation = "Power control is unavailable because the state may be stale."
            case .unknown:
                explanation = "Power control is unavailable because the current state is unknown."
            case .unsupported:
                explanation = "Power control is unavailable for this unsupported integration."
            case .current:
                explanation = "Power control is unavailable."
            }
        }
        return DetailPowerControlPresentation(command: command, title: title, isEnabled: false, disabledExplanation: explanation)
    }

    private static func availabilityExplanation(device: Device, tile: DeviceTilePresentation, health: AdapterHealth) -> String {
        if device.capabilities.isEmpty {
            return "This device doesn’t expose a currently modelled HOMEos capability."
        }
        switch tile.availability {
        case .unsupported:
            return "This integration or feature is unsupported."
        case .offline:
            if health.state == .needsAuthentication {
                return "Sign in is required before HOMEos can confirm or control this device."
            }
            if health.state == .notConfigured {
                return "The integration is not set up, so this cached device cannot be confirmed or controlled."
            }
            return "The device is offline or unreachable. Last-known values are not current state."
        case .stale:
            return "The state may be stale. It is not presented as currently confirmed."
        case .unknown:
            return "HOMEos does not know the current state for this device."
        case .current:
            return "Current confirmed state. Periodic refreshes can still have a short delay."
        }
    }

    private static func lastUpdatedText(device: Device, now: Date) -> String {
        let coarse = ShellTimeFormatter.coarseTimestamp(for: device.state.updatedAt, now: now)
        let exact = ShellTimeFormatter.timeOfDay(for: device.state.updatedAt)
        if device.state.isStale {
            return "Last updated \(coarse) at \(exact) · may be stale"
        }
        return "Last updated \(coarse) at \(exact)"
    }

    private static func capabilityRows(for device: Device) -> [CapabilityRowPresentation] {
        if device.capabilities.isEmpty {
            return [CapabilityRowPresentation(
                kind: .connectivity,
                title: "No modelled capabilities",
                valueText: "HOMEos does not expose invented controls for this device.",
                symbolName: SymbolCatalog.status.unknownFallback.activeName
            )]
        }
        return device.capabilities.map { capability in
            let spec = SymbolCatalog.spec(for: capability.kind)
            var valueText = capabilityValueText(capability)
            var symbolName = spec.activeName
            if capability.kind == .battery, let percent = device.state[.batteryPercent]?.intValue {
                // A static full-battery glyph would falsely imply a full
                // battery. Use the legacy iPadOS-15 level-aware glyph and the
                // explicit confirmed/last-updated percentage instead.
                symbolName = SymbolCatalog.batterySymbolName(percent: percent)
                valueText = "Battery \(percent)%"
            }
            return CapabilityRowPresentation(
                kind: capability.kind,
                title: capabilityTitle(capability.kind),
                valueText: valueText,
                symbolName: symbolName
            )
        }
    }

    private static func capabilityTitle(_ kind: CapabilityKind) -> String {
        switch kind {
        case .power: return "Power"
        case .brightness: return "Brightness"
        case .colorHSV: return "Colour"
        case .colorTemperature: return "Colour temperature"
        case .lightEffect: return "Light effects"
        case .thermostat: return "Thermostat"
        case .heatingBoost: return "Heating boost"
        case .heatOnDemand: return "Heat on Demand"
        case .hotWater: return "Hot water"
        case .camera: return "Camera"
        case .motionSensor: return "Motion sensor"
        case .temperatureSensor: return "Temperature sensor"
        case .humiditySensor: return "Humidity sensor"
        case .motionEvents: return "Motion events"
        case .dingEvents: return "Doorbell events"
        case .battery: return "Battery"
        case .connectivity: return "Connectivity"
        case .energyMetering: return "Energy metering"
        case .contactSensor: return "Contact sensor"
        case .cameraLight: return "Camera light"
        case .siren: return "Siren"
        }
    }

    private static func capabilityValueText(_ capability: Capability) -> String? {
        switch capability {
        case .power(let power):
            return power.isWritable ? "Writable power control" : "Read-only power state"
        case .brightness(let brightness):
            return "\(brightness.minimumPercent)–\(brightness.maximumPercent)%"
        case .colorHSV(let color):
            return "Hue up to \(color.maximumHueDegrees)°"
        case .colorTemperature(let range):
            return "\(range.minimumKelvin)–\(range.maximumKelvin) K"
        case .lightEffect(let effects):
            return effects.effectIDs.isEmpty ? "No reported effects" : "\(effects.effectIDs.count) reported effects"
        case .thermostat(let thermostat):
            return "\(formatCelsius(thermostat.minimumCelsius))–\(formatCelsius(thermostat.maximumCelsius))"
        case .heatingBoost(let boost):
            if let minutes = boost.maximumMinutes {
                return "Up to \(minutes) min"
            }
            return "Boost supported"
        case .heatOnDemand:
            return "Sensitive control; detailed controls are not available in this shell yet"
        case .hotWater(let hotWater):
            return hotWater.supportsBoost ? "Modes and boost reported" : "Modes reported"
        case .camera(let camera):
            var parts: [String] = []
            parts.append(camera.supportsSnapshot ? "snapshot capability" : "no snapshot capability")
            parts.append(camera.supportsLiveStream ? "live-stream capability reported" : "live view isn’t available in HOMEos")
            parts.append(camera.supportsRecordingHistory ? "recording history capability" : "no recording-history capability")
            return parts.joined(separator: " · ")
        case .motionSensor, .temperatureSensor, .humiditySensor, .motionEvents, .dingEvents,
             .battery, .connectivity, .contactSensor:
            return "Read-only state"
        case .energyMetering(let metering):
            return metering.measurementKeys.isEmpty ? "Measurements reported" : "\(metering.measurementKeys.count) measurements"
        case .cameraLight:
            return "Power control for the camera light"
        case .siren:
            return "Sensitive control; detailed controls are not available in this shell yet"
        }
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
        return attention == 1 ? "1 unavailable, stale or unknown" : "\(attention) unavailable, stale or unknown"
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
            return device.state[.heatingAction]?.stringValue == HeatingAction.heating.rawValue
                || device.state[.hotWaterMode]?.stringValue == HotWaterMode.manual.rawValue
                || device.state[.heatOnDemandEnabled]?.boolValue == true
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
        var detail = lightDevices.isEmpty ? "Only light capabilities are counted; power-only plugs are not guessed." : nil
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
        let availabilityAttention = attentionCount(for: securityDevices, snapshot: snapshot)
        let activeSirens = securityDevices.filter { device in
            device.state[.sirenActive]?.boolValue == true
                && ShellDeviceAvailability.resolve(device: device, adapterHealth: snapshot.adapterHealth[device.integrationID]) == .current
        }.count
        let attention = availabilityAttention + activeSirens
        let value: String
        if securityDevices.isEmpty {
            value = "No security devices"
        } else if attention == 0 {
            value = "No attention"
        } else {
            value = attention == 1 ? "1 needs attention" : "\(attention) need attention"
        }
        var detail = securityDevices.isEmpty ? nil : countText(securityDevices.count)
        if activeSirens > 0 {
            detail = [detail, "siren active"].compactMap { $0 }.joined(separator: " · ")
        }
        return SummaryCapsulePresentation(
            kind: .securityCamera,
            title: "Security & cameras",
            valueText: value,
            detailText: detail,
            systemImageName: SymbolCatalog.spec(for: .camera).activeName,
            tone: activeSirens > 0 ? .critical : (attention > 0 ? .warning : .success)
        )
    }

    private static func integrationsCapsule(snapshot: ShellSnapshot) -> SummaryCapsulePresentation {
        let healthValues = snapshot.integrations.map { integration in
            snapshot.adapterHealth[integration.id] ?? integration.health
        }
        if healthValues.isEmpty {
            return SummaryCapsulePresentation(
                kind: .integrations,
                title: "Integrations",
                valueText: "None set up",
                detailText: "Open Integrations or Diagnostics to sign in.",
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

        let value: String
        let detail: String
        let symbol: SymbolSpec
        let tone: SummaryTone
        if needsAuthentication > 0 {
            value = needsAuthentication == 1 ? "1 sign-in needed" : "\(needsAuthentication) sign-ins needed"
            detail = "User action required."
            symbol = SymbolCatalog.status.authenticationRequired
            tone = .critical
        } else if offline > 0 {
            value = offline == 1 ? "1 offline" : "\(offline) offline"
            detail = "Cached device state may remain."
            symbol = SymbolCatalog.status.connectivityOffline
            tone = .warning
        } else if degraded > 0 {
            value = degraded == 1 ? "1 degraded" : "\(degraded) degraded"
            detail = "Some capabilities may be uncertain."
            symbol = SymbolCatalog.status.warningDegraded
            tone = .warning
        } else if unsupported > 0 {
            value = unsupported == 1 ? "1 unsupported" : "\(unsupported) unsupported"
            detail = "Unsupported integrations cannot control devices."
            symbol = SymbolCatalog.status.criticalUnsupported
            tone = .critical
        } else if notConfigured > 0 {
            value = notConfigured == 1 ? "1 not set up" : "\(notConfigured) not set up"
            detail = "Open Integrations or Diagnostics to continue."
            symbol = SymbolCatalog.status.add
            tone = .neutral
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

    // MARK: Activity

    private static func makeActivityRows(snapshot: ShellSnapshot) -> [ShellActivityRowPresentation] {
        snapshot.recentActivity.compactMap { event in
            switch event.kind {
            case .deviceUpdated, .deviceStateChanged, .loadingStateChanged:
                // These are live-only invalidations. They are not durable
                // activity even when an in-memory test backend exposes them.
                return nil
            default:
                break
            }
            return ShellActivityRowPresentation(
                eventID: event.id,
                kindTitle: activityKindTitle(event.kind),
                summary: activitySummary(event: event, snapshot: snapshot),
                timestampText: ShellTimeFormatter.coarseTimestamp(for: event.occurredAt, now: snapshot.generatedAt),
                symbolName: activitySymbol(event.kind).activeName,
                tone: activityTone(event.kind)
            )
        }
    }

    /// User-facing activity copy. HomeEvent payloads can carry diagnostic
    /// detail for the advanced UI; normal activity rows deliberately use
    /// structured kind/entity information instead of echoing adapter jargon,
    /// endpoint text or implementation identifiers.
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
                return "Motion detected by \(name). Ring history can be delayed."
            }
            return "Ring motion detected. Ring history can be delayed."
        case .ringDing:
            if let name = deviceName() {
                return "Doorbell pressed at \(name). Ring history can be delayed."
            }
            return "Ring doorbell pressed. Ring history can be delayed."
        case .diagnostic:
            return "Diagnostic information was recorded. Technical detail is in Diagnostics."
        default:
            // Integration, room and Ring/device user-visible names are already
            // safe entity copy. AI confirmation summaries are user/proposal
            // summaries rather than raw adapter errors.
            return event.summary
        }
    }

    private static func activityKindTitle(_ kind: HomeEventKind) -> String {
        switch kind {
        case .deviceRemoved: return "Device removed"
        case .adapterHealthChanged: return "Integration health"
        case .integrationAdded: return "Integration added"
        case .integrationUpdated: return "Integration updated"
        case .integrationRemoved: return "Integration removed"
        case .roomAdded: return "Room added"
        case .roomUpdated: return "Room updated"
        case .roomRemoved: return "Room removed"
        case .commandAccepted: return "Command accepted"
        case .commandCompleted: return "Command completed"
        case .commandFailed: return "Command failed"
        case .ringMotion: return "Ring motion"
        case .ringDing: return "Ring doorbell"
        case .aiConfirmationRequested: return "AI confirmation requested"
        case .aiConfirmationApproved: return "AI confirmation approved"
        case .aiConfirmationRejected: return "AI confirmation rejected"
        case .aiConfirmationExpired: return "AI confirmation expired"
        case .diagnostic: return "Diagnostics"
        case .deviceUpdated, .deviceStateChanged, .loadingStateChanged:
            return "State invalidation"
        }
    }

    private static func activitySymbol(_ kind: HomeEventKind) -> SymbolSpec {
        switch kind {
        case .commandCompleted, .integrationAdded, .roomAdded:
            return SymbolCatalog.status.readySuccess
        case .commandFailed, .integrationRemoved, .deviceRemoved:
            return SymbolCatalog.status.criticalUnsupported
        case .adapterHealthChanged, .diagnostic:
            return SymbolCatalog.status.warningDegraded
        case .ringMotion:
            return SymbolCatalog.spec(for: .motionEvents)
        case .ringDing:
            return SymbolCatalog.spec(for: .dingEvents)
        case .aiConfirmationRequested, .aiConfirmationApproved, .aiConfirmationRejected, .aiConfirmationExpired:
            return SymbolCatalog.status.information
        case .commandAccepted:
            return SymbolCatalog.status.refresh
        case .integrationUpdated, .roomUpdated, .roomRemoved:
            return SymbolCatalog.status.information
        case .deviceUpdated, .deviceStateChanged, .loadingStateChanged:
            return SymbolCatalog.status.refresh
        }
    }

    private static func activityTone(_ kind: HomeEventKind) -> SummaryTone {
        switch kind {
        case .commandFailed, .integrationRemoved, .deviceRemoved:
            return .critical
        case .adapterHealthChanged, .diagnostic, .aiConfirmationExpired:
            return .warning
        case .commandCompleted, .integrationAdded, .roomAdded, .aiConfirmationApproved:
            return .success
        default:
            return .neutral
        }
    }

    // MARK: Integrations

    private static func makeIntegrationRows(snapshot: ShellSnapshot) -> [IntegrationRowPresentation] {
        IntegrationKind.allCases.map { kind in
            let integration = snapshot.integrations.first { $0.kind == kind }
            let health = integration.flatMap { snapshot.adapterHealth[$0.id] } ?? integration?.health ?? .notConfigured
            let displayName = integration?.displayName ?? defaultIntegrationName(kind)
            let refreshing = integration.map { snapshot.loadingState.refreshingIntegrationIDs.contains($0.id) } ?? false
            return IntegrationRowPresentation(
                kind: kind,
                title: displayName,
                stateTitle: refreshing ? "Checking now…" : integrationStateTitle(health.state),
                detailText: integrationDetailText(kind: kind, health: health, isConfigured: integration != nil, isRefreshing: refreshing),
                healthState: health.state,
                isRefreshing: refreshing,
                isConfigured: integration != nil,
                symbolName: integrationSymbol(health.state).activeName,
                tone: integrationTone(health.state)
            )
        }
    }

    static func defaultIntegrationName(_ kind: IntegrationKind) -> String {
        switch kind {
        case .tapo: return "Tapo"
        case .hive: return "Hive"
        case .ring: return "Ring"
        }
    }

    static func integrationStateTitle(_ state: AdapterHealthState) -> String {
        switch state {
        case .notConfigured: return "Not set up"
        case .authenticating: return "Signing in…"
        case .needsAuthentication: return "Sign in required"
        case .ready: return "Ready"
        case .degraded: return "Degraded"
        case .offline: return "Offline"
        case .unsupported: return "Unsupported"
        }
    }

    private static func humanReadableList(_ items: [String]) -> String {
        switch items.count {
        case 0:
            return ""
        case 1:
            return items[0]
        case 2:
            return "\(items[0]) and \(items[1])"
        default:
            return items.dropLast().joined(separator: ", ") + ", and \(items[items.count - 1])"
        }
    }

    private static func integrationDetailText(
        kind: IntegrationKind,
        health: AdapterHealth,
        isConfigured: Bool,
        isRefreshing: Bool
    ) -> String {
        let base: String
        switch health.state {
        case .notConfigured:
            base = "Not set up. Open Diagnostics to sign in and manage \(defaultIntegrationName(kind))."
        case .authenticating:
            base = "Signing in. Continue authentication in Diagnostics if the service asks for more input."
        case .needsAuthentication:
            base = "Sign in required for \(defaultIntegrationName(kind)). Open Diagnostics to authenticate."
        case .ready:
            base = "Integration is ready. This does not prove every device is online. Manage sign-in and advanced state in Diagnostics."
        case .degraded:
            let orderedAffected = CapabilityKind.allCases.filter { health.affectedCapabilities.contains($0) }
            if orderedAffected.isEmpty {
                base = "Degraded. Some capabilities may be unavailable or uncertain. Diagnostics has detailed state."
            } else {
                let affectedText = humanReadableList(orderedAffected.map { capabilityTitle($0).lowercased() })
                if orderedAffected.contains(.motionEvents) || orderedAffected.contains(.dingEvents) {
                    base = "Degraded. Affected: \(affectedText). Event history can be delayed or unavailable and is not realtime."
                } else {
                    base = "Degraded. Affected: \(affectedText). State for these capabilities may be unavailable or uncertain."
                }
            }
        case .offline:
            base = "Offline. Cached device state may remain. Polling resumes when HOMEos returns to the foreground."
        case .unsupported:
            base = "This integration or feature is unsupported."
        }
        if isRefreshing {
            return "Checking now… \(base)"
        }
        if !isConfigured && health.state != .notConfigured {
            return "No local instance is configured. \(base)"
        }
        return base
    }

    private static func integrationSymbol(_ state: AdapterHealthState) -> SymbolSpec {
        switch state {
        case .ready: return SymbolCatalog.status.readySuccess
        case .degraded, .authenticating: return SymbolCatalog.status.warningDegraded
        case .offline: return SymbolCatalog.status.connectivityOffline
        case .needsAuthentication, .notConfigured: return SymbolCatalog.status.authenticationRequired
        case .unsupported: return SymbolCatalog.status.criticalUnsupported
        }
    }

    private static func integrationTone(_ state: AdapterHealthState) -> SummaryTone {
        switch state {
        case .ready: return .success
        case .degraded, .offline, .authenticating: return .warning
        case .needsAuthentication, .unsupported: return .critical
        case .notConfigured: return .neutral
        }
    }
}
