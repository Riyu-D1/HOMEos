import CoreGraphics
import Foundation
import HomeAppCore
import HomeCore

/// Semantic emphasis for dashboard summary capsules. Exact colors remain in
/// the design-system state/color tokens at the view boundary.
enum DashboardSummaryEmphasis: String, Equatable, Sendable {
    case neutral
    case success
    case warning
}

enum DashboardSummaryKind: String, CaseIterable, Equatable, Sendable {
    case climate
    case lights
    case securityCamera
    case integrationHealth
}

/// One compact, non-interactive status capsule. It summarizes currently
/// published snapshots only; it never claims realtime delivery.
struct DashboardSummaryCapsule: Identifiable, Equatable, Sendable {
    var kind: DashboardSummaryKind
    var title: String
    var value: String
    var symbolName: String
    var emphasis: DashboardSummaryEmphasis

    var id: DashboardSummaryKind { kind }
}

/// The mandatory Favourites section. It exists as a section even when empty,
/// because Favourites is a required user-facing organization feature rather
/// than a conditional decoration.
struct DashboardFavouritesSection: Equatable, Sendable {
    var title: String
    var tiles: [DeviceTilePresentation]

    var isEmpty: Bool { tiles.isEmpty }
}

/// One room section on the dashboard. Empty known rooms remain present so the
/// dashboard can honestly say that the room has no devices instead of
/// silently omitting user structure.
struct DashboardRoomSection: Identifiable, Equatable, Sendable {
    var key: RoomGroupKey
    var title: String
    var tiles: [DeviceTilePresentation]

    var id: RoomGroupKey { key }
    var isEmpty: Bool { tiles.isEmpty }
}

/// Fully precomputed dashboard presentation input for the SwiftUI view layer.
struct DashboardPresentation: Equatable, Sendable {
    var summaryCapsules: [DashboardSummaryCapsule]
    var favourites: DashboardFavouritesSection
    var roomSections: [DashboardRoomSection]
}

/// Pure builder for dashboard presentation. It consumes authoritative
/// HomeStore snapshots (or deterministic sample/test snapshots) and performs
/// all sorting/filtering/formatting outside SwiftUI `body` evaluation.
enum DashboardPresenter {
    static func makePresentation(
        devices: [Device],
        rooms: [Room],
        favouriteDeviceIDs: Set<DeviceID>,
        pendingCommands: [PendingCommandKey: PendingCommand],
        commandErrors: [PendingCommandKey: CommandErrorState],
        adapterHealth: [IntegrationID: AdapterHealth],
        integrations: [IntegrationInstance],
        locale: Locale = .current,
        now: Date = Date()
    ) -> DashboardPresentation {
        let sortedRooms = HomeModelOrganization.sortedRooms(rooms)
        let sortedDevices = HomeModelOrganization.sortedDevices(devices)
        let roomNames = Dictionary(uniqueKeysWithValues: sortedRooms.map { ($0.id, $0.name) })
        let integrationNames = Dictionary(uniqueKeysWithValues: integrations.map { ($0.id, $0.displayName) })
        let powerKey: (DeviceID) -> PendingCommandKey = { deviceID in
            PendingCommandKey(deviceID: deviceID, control: .power)
        }

        func tile(for device: Device, showsRoomName: Bool) -> DeviceTilePresentation {
            let key = powerKey(device.id)
            return DeviceTilePresenter.presentation(
                for: device,
                roomName: device.roomID.flatMap { roomNames[$0] },
                pendingCommand: pendingCommands[key],
                adapterHealth: adapterHealth[device.integrationID],
                integrationDisplayName: integrationNames[device.integrationID],
                commandError: commandErrors[key],
                showsRoomName: showsRoomName,
                locale: locale,
                now: now
            )
        }

        let favouriteDevices = HomeModelOrganization.favouriteDevices(
            devices: sortedDevices,
            favouriteDeviceIDs: favouriteDeviceIDs
        )
        let existingFavouriteIDs = Set(favouriteDevices.map(\.id))
        let favouriteTiles = favouriteDevices.map { tile(for: $0, showsRoomName: true) }

        // A device shown in Favourites is not duplicated in its room group.
        // The room grouping input is therefore explicitly the non-favourite
        // remainder, as required by the composition contract.
        let nonFavouriteDevices = sortedDevices.filter { !existingFavouriteIDs.contains($0.id) }
        let groups = HomeModelOrganization.roomGroups(devices: nonFavouriteDevices, rooms: sortedRooms)
        let roomSections = groups.map { group in
            DashboardRoomSection(
                key: group.key,
                title: group.room?.name ?? "Unassigned",
                tiles: group.devices.map { tile(for: $0, showsRoomName: false) }
            )
        }

        return DashboardPresentation(
            summaryCapsules: summaryCapsules(
                devices: sortedDevices,
                adapterHealth: adapterHealth,
                integrations: integrations
            ),
            favourites: DashboardFavouritesSection(title: "Favourites", tiles: favouriteTiles),
            roomSections: roomSections
        )
    }

    // MARK: Summary capsules

    private static func summaryCapsules(
        devices: [Device],
        adapterHealth: [IntegrationID: AdapterHealth],
        integrations: [IntegrationInstance]
    ) -> [DashboardSummaryCapsule] {
        [
            climateCapsule(devices: devices, adapterHealth: adapterHealth),
            lightsCapsule(devices: devices, adapterHealth: adapterHealth),
            securityCapsule(devices: devices, adapterHealth: adapterHealth),
            integrationCapsule(adapterHealth: adapterHealth, integrations: integrations)
        ]
    }

    private static func climateCapsule(
        devices: [Device],
        adapterHealth: [IntegrationID: AdapterHealth]
    ) -> DashboardSummaryCapsule {
        let climateDevices = devices.filter {
            $0.supports(.thermostat)
                || $0.supports(.heatingBoost)
                || $0.supports(.heatOnDemand)
                || $0.supports(.hotWater)
                || $0.supports(.temperatureSensor)
        }
        guard !climateDevices.isEmpty else {
            return capsule(.climate, title: "Climate", value: "No climate devices", symbol: "thermometer.sun")
        }

        let currentDevices = climateDevices.filter { hasUsableCurrentState($0, adapterHealth: adapterHealth) }
        let heatingCount = currentDevices.filter {
            $0.state[.heatingAction]?.stringValue == HeatingAction.heating.rawValue
        }.count
        let temperatureCount = currentDevices.filter { $0.state[.temperatureCelsius]?.doubleValue != nil }.count
        let unavailableCount = climateDevices.count - currentDevices.count

        var value: String
        var emphasis: DashboardSummaryEmphasis = .neutral
        let unavailableOnly = heatingCount == 0 && temperatureCount == 0 && unavailableCount > 0
        if heatingCount > 0 {
            value = countText(heatingCount, singular: "heating", plural: "heating")
        } else if temperatureCount > 0 {
            value = countText(temperatureCount, singular: "temperature reading", plural: "temperature readings")
        } else if unavailableCount > 0 {
            value = countText(unavailableCount, singular: "unavailable", plural: "unavailable")
            emphasis = .warning
        } else {
            value = "No current climate state"
        }
        // Positive climate activity must not hide uncertainty elsewhere in the
        // climate group. The capsule remains compact but still carries the
        // attention count explicitly instead of looking fully current/healthy.
        if unavailableCount > 0 && !unavailableOnly {
            value += " · \(unavailableCount) unavailable"
            emphasis = .warning
        }
        return capsule(.climate, title: "Climate", value: value, symbol: "thermometer.sun", emphasis: emphasis)
    }

    private static func lightsCapsule(
        devices: [Device],
        adapterHealth: [IntegrationID: AdapterHealth]
    ) -> DashboardSummaryCapsule {
        // Lighting is capability evidence (brightness/colour/effect), never a
        // product-name inference. A power-only device named “light” is not a
        // lighting-capability device in this summary.
        let lightDevices = devices.filter {
            $0.supports(.brightness)
                || $0.supports(.colorHSV)
                || $0.supports(.colorTemperature)
                || $0.supports(.lightEffect)
        }
        guard !lightDevices.isEmpty else {
            return capsule(.lights, title: "Lights", value: "No light devices", symbol: "lightbulb")
        }

        var confirmedOnCount = 0
        var unavailableCount = 0
        for device in lightDevices {
            let health = adapterHealth[device.integrationID]
            if !hasUsableCurrentState(device, adapterHealth: adapterHealth) {
                unavailableCount += 1
            }
            if DevicePowerPresenter.presentation(for: device, adapterHealth: health).status == .on {
                confirmedOnCount += 1
            }
        }

        var value = "\(confirmedOnCount) of \(lightDevices.count) on"
        let emphasis: DashboardSummaryEmphasis
        if unavailableCount > 0 {
            value += " · \(unavailableCount) unavailable"
            emphasis = .warning
        } else {
            emphasis = .neutral
        }
        return capsule(.lights, title: "Lights", value: value, symbol: "lightbulb", emphasis: emphasis)
    }

    private static func securityCapsule(
        devices: [Device],
        adapterHealth: [IntegrationID: AdapterHealth]
    ) -> DashboardSummaryCapsule {
        let securityDevices = devices.filter {
            $0.supports(.camera)
                || $0.supports(.motionSensor)
                || $0.supports(.motionEvents)
                || $0.supports(.dingEvents)
                || $0.supports(.contactSensor)
                || $0.supports(.siren)
        }
        guard !securityDevices.isEmpty else {
            return capsule(.securityCamera, title: "Security", value: "No security devices", symbol: "camera")
        }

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
            !hasUsableCurrentState($0, adapterHealth: adapterHealth)
        }.count
        let currentDevices = attentionDevices.filter {
            hasUsableCurrentState($0, adapterHealth: adapterHealth)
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
            adapterHealth: adapterHealth
        ) {
            uncertaintyParts.append(degradedUncertainty)
        }

        var value: String
        var emphasis: DashboardSummaryEmphasis = .neutral
        if !attentionParts.isEmpty {
            value = attentionParts.joined(separator: " · ")
            emphasis = .warning
            if !uncertaintyParts.isEmpty {
                value += " · \(uncertaintyParts.joined(separator: " · "))"
            }
        } else if !uncertaintyParts.isEmpty {
            value = uncertaintyParts.joined(separator: " · ")
            emphasis = .warning
        } else {
            // “Reported” is deliberate evidence wording. It avoids turning the
            // absence of a persistent attention key into an impossible promise
            // that no security-relevant event could have occurred elsewhere.
            value = "No attention reported"
        }

        return capsule(
            .securityCamera,
            title: "Security",
            value: value,
            symbol: "camera",
            emphasis: emphasis
        )
    }

    private static func hasSecurityAttentionEvidence(_ device: Device) -> Bool {
        device.state[.sirenActive]?.boolValue != nil
            || device.state[.motionDetected]?.boolValue != nil
            || device.state[.contactOpen]?.boolValue != nil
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
            return "Event history uncertain"
        }
        return nil
    }

    private static func integrationCapsule(
        adapterHealth: [IntegrationID: AdapterHealth],
        integrations: [IntegrationInstance]
    ) -> DashboardSummaryCapsule {
        let healths: [AdapterHealth]
        if integrations.isEmpty {
            healths = Array(adapterHealth.values)
        } else {
            healths = integrations.map { adapterHealth[$0.id] ?? $0.health }
        }
        guard !healths.isEmpty else {
            return capsule(.integrationHealth, title: "Integrations", value: "No integrations", symbol: "puzzlepiece")
        }

        let blockingCount = healths.filter {
            switch $0.state {
            case .notConfigured, .needsAuthentication, .offline, .unsupported:
                return true
            case .authenticating, .ready, .degraded:
                return false
            }
        }.count
        let degradedCount = healths.filter { $0.state == .degraded }.count
        let authenticatingCount = healths.filter { $0.state == .authenticating }.count
        let readyCount = healths.filter { $0.state == .ready }.count

        if blockingCount > 0 {
            var value = countText(blockingCount, singular: "needs attention", plural: "need attention")
            // A hard failure must not hide a concurrently degraded integration.
            // Structured degraded-capability uncertainty remains visible even
            // in mixed health states; the capsule is allowed to wrap rather
            // than compressing critical truth away.
            if degradedCount > 0 {
                value += " · \(countText(degradedCount, singular: "degraded", plural: "degraded"))"
                if let uncertainty = degradedUncertaintyText(healths: healths.filter { $0.state == .degraded }) {
                    value += " · \(uncertainty)"
                }
            }
            return capsule(
                .integrationHealth,
                title: "Integrations",
                value: value,
                symbol: "puzzlepiece",
                emphasis: .warning
            )
        }
        if degradedCount > 0 {
            var value = countText(degradedCount, singular: "degraded", plural: "degraded")
            if let uncertainty = degradedUncertaintyText(healths: healths.filter { $0.state == .degraded }) {
                value += " · \(uncertainty)"
            }
            return capsule(
                .integrationHealth,
                title: "Integrations",
                value: value,
                symbol: "puzzlepiece",
                emphasis: .warning
            )
        }
        if authenticatingCount > 0 {
            return capsule(
                .integrationHealth,
                title: "Integrations",
                value: countText(authenticatingCount, singular: "signing in", plural: "signing in"),
                symbol: "puzzlepiece"
            )
        }
        return capsule(
            .integrationHealth,
            title: "Integrations",
            value: countText(readyCount, singular: "ready", plural: "ready"),
            symbol: "puzzlepiece",
            emphasis: .success
        )
    }

    private static func capsule(
        _ kind: DashboardSummaryKind,
        title: String,
        value: String,
        symbol: String,
        emphasis: DashboardSummaryEmphasis = .neutral
    ) -> DashboardSummaryCapsule {
        DashboardSummaryCapsule(kind: kind, title: title, value: value, symbolName: symbol, emphasis: emphasis)
    }

    /// Compact structured uncertainty text for degraded integrations. This
    /// deliberately uses `affectedCapabilities` rather than copying adapter
    /// messages into normal UI: backend messages can contain implementation
    /// detail, while the capability list is stable product meaning.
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
        }
    }

    private static func countText(_ count: Int, singular: String, plural: String) -> String {
        // The count is always explicit, so invariant English participles such
        // as “heating”/“degraded” remain truthful. Nouns use their plural.
        if count == 1 {
            return "1 \(singular)"
        }
        return "\(count) \(plural)"
    }

    /// Whether a snapshot may be treated as current for aggregate counts.
    /// Offline/unknown/stale/unreachable states and blocking integration
    /// health never become “current” merely because they contain a cached
    /// last-known value.
    private static func hasUsableCurrentState(
        _ device: Device,
        adapterHealth: [IntegrationID: AdapterHealth]
    ) -> Bool {
        if let health = adapterHealth[device.integrationID] {
            switch health.state {
            case .notConfigured, .needsAuthentication, .offline, .unsupported:
                return false
            case .authenticating, .ready, .degraded:
                break
            }
        }
        return device.connectivity != .offline
            && device.connectivity != .unknown
            && device.state.isReachable
            && !device.state.isStale
    }
}

/// Composition space reserved for the future floating Ask HOMEos command bar.
///
/// The bar is intentionally not implemented in this component. The smallest
/// truthful reservation is therefore derived only from known requirements: a
/// future interactive capsule must be at least the 44 pt hit-target height and
/// must keep one tile-spacing gap between itself and final-row content. Taller
/// real bar designs can pass a larger measured overlay height to the dashboard
/// without changing tile layout code. This is composition space only; no fake
/// Ask bar is rendered.
enum DashboardCompositionLayout {
    static let defaultReservedOverlayHeight: CGFloat = Theme.HitTarget.minimum

    static func bottomContentInset(
        safeAreaBottom: CGFloat,
        overlayHeight: CGFloat = defaultReservedOverlayHeight
    ) -> CGFloat {
        max(0, overlayHeight) + Theme.Spacing.tileSpacing + max(0, safeAreaBottom)
    }
}

/// Column behavior for the four compact summary capsules. It reuses the tile
/// width/gap/margin constants rather than introducing a competing grid, wraps
/// to fewer columns in narrow widths and exactly one column at accessibility
/// Dynamic Type sizes.
enum DashboardSummaryLayout {
    static func columnCount(availableWidth: CGFloat, isAccessibilityTextSize: Bool) -> Int {
        if isAccessibilityTextSize { return 1 }
        if TileGridLayout.minimumDetailWidth(forColumns: 4) <= availableWidth {
            return 4
        }
        if TileGridLayout.minimumDetailWidth(forColumns: 2) <= availableWidth {
            return 2
        }
        return 1
    }
}
