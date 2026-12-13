import Foundation
import HomeCore

enum IntegrationCopy {
    static let emptyState = "No integrations are set up."
}

/// Product copy and deterministic ordering for the first-party integrations
/// supported by this settings surface.
enum IntegrationCatalog {
    /// Canonical owner-facing order. HOMEos currently supports one canonical
    /// instance of each kind; the backend owns the canonical ID mapping.
    static let supportedKinds: [IntegrationKind] = [.tapo, .hive, .ring]

    static func displayName(for kind: IntegrationKind) -> String {
        switch kind {
        case .tapo: return "Tapo"
        case .hive: return "Hive"
        case .ring: return "Ring"
        }
    }

    static func sortIndex(for kind: IntegrationKind) -> Int {
        supportedKinds.firstIndex(of: kind) ?? supportedKinds.count
    }

    /// Kinds that do not already have a configured canonical instance. Hiding
    /// configured kinds prevents an accidental destructive reconfigure through
    /// `configureIntegration`, which replaces an existing canonical instance.
    static func availableKinds(existingIntegrations: [IntegrationInstance]) -> [IntegrationKind] {
        let configuredKinds = Set(existingIntegrations.map(\.kind))
        return supportedKinds.filter { !configuredKinds.contains($0) }
    }
}

/// Deterministic integration ordering used by list and detail presentation.
/// Canonical kind order wins first; display name and ID are stable tie-breakers.
enum IntegrationSorting {
    static func sorted(_ integrations: [IntegrationInstance]) -> [IntegrationInstance] {
        integrations.sorted { lhs, rhs in
            let lhsKind = IntegrationCatalog.sortIndex(for: lhs.kind)
            let rhsKind = IntegrationCatalog.sortIndex(for: rhs.kind)
            if lhsKind != rhsKind { return lhsKind < rhsKind }

            let nameComparison = lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName)
            if nameComparison != .orderedSame { return nameComparison == .orderedAscending }
            return lhs.id.rawValue < rhs.id.rawValue
        }
    }
}

/// UI-local mutation state for refresh, sign-out and removal. Authentication
/// is deliberately not stored here: it is a separate flow state and must never
/// be conflated with adapter health or routine backend work.
struct IntegrationOperationState: Equatable, Sendable {
    var isRefreshing = false
    var isSigningOut = false
    var isRemoving = false

    var isBusy: Bool {
        isRefreshing || isSigningOut || isRemoving
    }
}

/// Action availability with an optional concise explanation for unavailable
/// refresh work. The rules are pure so the settings UI and tests share exactly
/// the same gating decisions.
struct IntegrationActionAvailability: Equatable, Sendable {
    var canRefresh: Bool
    var refreshDisabledReason: String?
    var canSignIn: Bool
    var canSignOut: Bool
    var canRemove: Bool
}

enum IntegrationActionGating {
    static func availability(
        integration: IntegrationInstance,
        health: AdapterHealth,
        operationState: IntegrationOperationState = IntegrationOperationState(),
        authenticationIsActive: Bool = false
    ) -> IntegrationActionAvailability {
        let blockedByWork = operationState.isBusy || authenticationIsActive || health.state == .authenticating

        var canRefresh = false
        var refreshDisabledReason: String?
        if !integration.isEnabled {
            refreshDisabledReason = "This integration is disabled."
        } else if blockedByWork {
            refreshDisabledReason = "Wait for the current integration work to finish."
        } else {
            switch health.state {
            case .ready, .degraded, .offline:
                canRefresh = true
            case .notConfigured:
                refreshDisabledReason = "Set up the integration before refreshing it."
            case .needsAuthentication:
                refreshDisabledReason = "Sign in before refreshing the integration."
            case .authenticating:
                refreshDisabledReason = "Wait for sign-in to finish or cancel it."
            case .unsupported:
                refreshDisabledReason = "This integration is unsupported in HOMEos."
            }
        }

        let canSignIn = !blockedByWork && (health.state == .notConfigured || health.state == .needsAuthentication)
        let canSignOut = !blockedByWork && health.state != .notConfigured && health.state != .authenticating
        let canRemove = !blockedByWork

        return IntegrationActionAvailability(
            canRefresh: canRefresh,
            refreshDisabledReason: refreshDisabledReason,
            canSignIn: canSignIn,
            canSignOut: canSignOut,
            canRemove: canRemove
        )
    }
}
