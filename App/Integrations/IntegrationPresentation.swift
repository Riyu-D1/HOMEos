import Foundation
import HomeCore

/// Non-color semantic treatment for integration health. The symbol and words
/// carry the state; the tone only chooses a supporting semantic color.
enum IntegrationHealthTone: String, Equatable, Sendable {
    case neutral
    case success
    case warning
    case critical
    case offline
    case authentication
}

/// Copy and symbolism for one adapter-health state. Raw adapter messages are
/// deliberately absent: health messages can contain implementation detail even
/// after backend redaction, so normal product copy uses the typed state,
/// capability list and retry estimate instead.
struct IntegrationHealthPresentation: Equatable, Sendable {
    var state: AdapterHealthState
    var title: String
    var detail: String
    var actionTitle: String?
    var symbolName: String
    var tone: IntegrationHealthTone
}

enum IntegrationHealthCopyMapper {
    static func presentation(
        for health: AdapterHealth,
        integrationName: String,
        now: Date = Date()
    ) -> IntegrationHealthPresentation {
        let retry = retryCopy(retryAt: health.retryAt, now: now)

        switch health.state {
        case .notConfigured:
            return IntegrationHealthPresentation(
                state: health.state,
                title: "Not set up",
                detail: "Set up \(integrationName) before HOMEos can use its devices.",
                actionTitle: "Set up \(integrationName)",
                symbolName: SymbolCatalog.status.authenticationRequired.activeName,
                tone: .authentication
            )
        case .authenticating:
            return IntegrationHealthPresentation(
                state: health.state,
                title: "Signing in",
                detail: "Signing in to \(integrationName)…",
                actionTitle: nil,
                symbolName: SymbolCatalog.status.authenticationRequired.activeName,
                tone: .authentication
            )
        case .needsAuthentication:
            return IntegrationHealthPresentation(
                state: health.state,
                title: "Sign in required",
                detail: "Sign in required for \(integrationName).",
                actionTitle: "Sign in",
                symbolName: SymbolCatalog.status.authenticationRequired.activeName,
                tone: .authentication
            )
        case .ready:
            return IntegrationHealthPresentation(
                state: health.state,
                title: "Ready",
                detail: "\(integrationName) is operating normally. This does not prove every device is online.",
                actionTitle: nil,
                symbolName: SymbolCatalog.status.readySuccess.activeName,
                tone: .success
            )
        case .degraded:
            var detail: String
            let affected = affectedCapabilityCopy(health.affectedCapabilities)
            if let issues = health.tapoDiscoveryIssues, !issues.isEmpty {
                detail = issues.joined(separator: "\n")
            } else if !affected.isEmpty {
                detail = "Some \(integrationName) features are degraded. Affected: \(affected)."
            } else if health.message != nil {
                detail = "\(integrationName) reports a problem. HOMEos doesn't know which features are affected."
            } else {
                detail = "Some \(integrationName) features may be unavailable."
            }
            detail.append(retry)
            return IntegrationHealthPresentation(
                state: health.state,
                title: "Degraded",
                detail: detail,
                actionTitle: nil,
                symbolName: SymbolCatalog.status.warningDegraded.activeName,
                tone: .warning
            )
        case .offline:
            return IntegrationHealthPresentation(
                state: health.state,
                title: "Offline",
                detail: "\(integrationName) is offline. Cached device state may remain.\(retry)",
                actionTitle: nil,
                symbolName: SymbolCatalog.status.connectivityOffline.activeName,
                tone: .offline
            )
        case .unsupported:
            return IntegrationHealthPresentation(
                state: health.state,
                title: "Unsupported",
                detail: "This \(integrationName) integration or one of its features is unsupported in HOMEos.",
                actionTitle: nil,
                symbolName: SymbolCatalog.status.criticalUnsupported.activeName,
                tone: .critical
            )
        }
    }

    /// Human-readable capability names in canonical `CapabilityKind` order.
    /// They are feature labels, not raw enum implementation names.
    static func affectedCapabilityCopy(_ capabilities: [CapabilityKind]) -> String {
        var unique = Set<CapabilityKind>()
        let ordered = CapabilityKind.allCases.filter { kind in
            capabilities.contains(kind) && unique.insert(kind).inserted
        }
        let names = ordered.map(displayName(for:))
        if names.count <= 3 {
            return names.joined(separator: ", ")
        }
        return names.prefix(3).joined(separator: ", ") + " and \(names.count - 3) more"
    }

    static func displayName(for capability: CapabilityKind) -> String {
        switch capability {
        case .power: return "Power"
        case .brightness: return "Brightness"
        case .colorHSV: return "Colour"
        case .colorTemperature: return "Colour temperature"
        case .lightEffect: return "Lighting effects"
        case .thermostat: return "Thermostat control"
        case .heatingBoost: return "Heating boost"
        case .heatOnDemand: return "Heat on Demand"
        case .hotWater: return "Hot water"
        case .camera: return "Cameras"
        case .motionSensor: return "Motion sensors"
        case .temperatureSensor: return "Temperature sensors"
        case .humiditySensor: return "Humidity sensors"
        case .motionEvents: return "Motion history"
        case .dingEvents: return "Doorbell history"
        case .battery: return "Battery state"
        case .connectivity: return "Connectivity"
        case .energyMetering: return "Energy metering"
        case .contactSensor: return "Contact sensors"
        case .cameraLight: return "Camera lights"
        case .siren: return "Sirens"
        case .deviceSchedule: return "Schedules"
        case .countdownTimer: return "Timers"
        case .awayMode: return "Away mode"
        }
    }

    private static func retryCopy(retryAt: Date?, now: Date) -> String {
        guard let retryAt else { return "" }
        let interval = retryAt.timeIntervalSince(now)
        if interval <= 0 {
            return " HOMEos can try again now."
        }
        if interval < 60 {
            return " HOMEos will try again in less than a minute."
        }
        let minutes = Int((interval / 60).rounded())
        if minutes <= 1 {
            return " HOMEos will try again in about 1 minute."
        }
        return " HOMEos will try again in about \(minutes) minutes."
    }
}

/// Row data consumed by the reusable integrations list view. It contains no
/// callbacks, adapter objects or secrets, so a later shell can construct it
/// from whichever store it owns.
struct IntegrationRowState: Equatable, Identifiable, Sendable {
    var id: IntegrationID
    var kind: IntegrationKind
    var displayName: String
    var health: IntegrationHealthPresentation
    var authenticationStatus: String?
    var authenticationIsActive: Bool
    var isRefreshing: Bool
    var actionAvailability: IntegrationActionAvailability
}

struct IntegrationListViewState: Equatable, Sendable {
    var rows: [IntegrationRowState]
    var availableKinds: [IntegrationKind]

    var isEmpty: Bool { rows.isEmpty }
}

/// Detail data for the settings-style integration surface. Sign-out and
/// destructive removal are exposed only on this surface, never in room tiles.
struct IntegrationDetailViewState: Equatable, Identifiable, Sendable {
    var id: IntegrationID
    var kind: IntegrationKind
    var displayName: String
    var health: IntegrationHealthPresentation
    var authenticationStatus: String?
    var authenticationIsActive: Bool
    var isRefreshing: Bool
    var isSigningOut: Bool
    var isRemoving: Bool
    var actionAvailability: IntegrationActionAvailability
    var showsDiagnosticsAction: Bool
    /// Addresses the owner typed in, versus addresses Tapo discovery reported.
    /// The detail surface lists them separately with individual remove/retry.
    var manualHosts: [String] = []
    var discoveredHosts: [String] = []
}

enum IntegrationPresentationFactory {
    static func listViewState(
        integrations: [IntegrationInstance],
        healthByID: [IntegrationID: AdapterHealth],
        operationStates: [IntegrationID: IntegrationOperationState] = [:],
        authenticationStates: [IntegrationID: IntegrationAuthenticationFlowState] = [:]
    ) -> IntegrationListViewState {
        let sorted = IntegrationSorting.sorted(integrations)
        return IntegrationListViewState(
            rows: sorted.map { integration in
                rowState(
                    integration: integration,
                    healthByID: healthByID,
                    operationStates: operationStates,
                    authenticationStates: authenticationStates
                )
            },
            availableKinds: IntegrationCatalog.availableKinds(existingIntegrations: sorted)
        )
    }

    static func detailViewState(
        integration: IntegrationInstance,
        healthByID: [IntegrationID: AdapterHealth],
        operationState: IntegrationOperationState = IntegrationOperationState(),
        authenticationState: IntegrationAuthenticationFlowState? = nil,
        showsDiagnosticsAction: Bool = false
    ) -> IntegrationDetailViewState {
        let health = healthByID[integration.id] ?? integration.health
        let authenticationIsActive = authenticationState?.phase.isInProgress == true
        let availability = IntegrationActionGating.availability(
            integration: integration,
            health: health,
            operationState: operationState,
            authenticationIsActive: authenticationIsActive
        )
        return IntegrationDetailViewState(
            id: integration.id,
            kind: integration.kind,
            displayName: displayName(for: integration),
            health: IntegrationHealthCopyMapper.presentation(for: health, integrationName: displayName(for: integration)),
            authenticationStatus: surfaceAuthenticationStatus(for: authenticationState),
            authenticationIsActive: authenticationIsActive,
            isRefreshing: operationState.isRefreshing,
            isSigningOut: operationState.isSigningOut,
            isRemoving: operationState.isRemoving,
            actionAvailability: availability,
            showsDiagnosticsAction: showsDiagnosticsAction,
            manualHosts: Self.hosts(from: integration.config["manualHosts"]),
            discoveredHosts: Self.hosts(from: integration.config["tapoDiscoveryHosts"])
        )
    }

    private static func rowState(
        integration: IntegrationInstance,
        healthByID: [IntegrationID: AdapterHealth],
        operationStates: [IntegrationID: IntegrationOperationState],
        authenticationStates: [IntegrationID: IntegrationAuthenticationFlowState]
    ) -> IntegrationRowState {
        let operationState = operationStates[integration.id] ?? IntegrationOperationState()
        let authenticationState = authenticationStates[integration.id]
        let health = healthByID[integration.id] ?? integration.health
        let authenticationIsActive = authenticationState?.phase.isInProgress == true
        let name = displayName(for: integration)
        return IntegrationRowState(
            id: integration.id,
            kind: integration.kind,
            displayName: name,
            health: IntegrationHealthCopyMapper.presentation(for: health, integrationName: name),
            authenticationStatus: surfaceAuthenticationStatus(for: authenticationState),
            authenticationIsActive: authenticationIsActive,
            isRefreshing: operationState.isRefreshing,
            actionAvailability: IntegrationActionGating.availability(
                integration: integration,
                health: health,
                operationState: operationState,
                authenticationIsActive: authenticationIsActive
            )
        )
    }

    private static func displayName(for integration: IntegrationInstance) -> String {
        let trimmed = integration.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? IntegrationCatalog.displayName(for: integration.kind) : trimmed
    }

    /// Authentication copy is independent of adapter-health copy. A completed
    /// sign-in is represented by health after the backend starts; the transient
    /// authentication state remains visible only while input/progress/failure
    /// or cancellation is relevant.
    private static func surfaceAuthenticationStatus(for state: IntegrationAuthenticationFlowState?) -> String? {
        guard let state, state.phase.isUserRelevant else { return nil }
        return state.statusCopy
    }

    private static func hosts(from value: String?) -> [String] {
        Set(TapoAdapter.parseHosts(value)).sorted()
    }
}
