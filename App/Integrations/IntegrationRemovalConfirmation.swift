import Foundation
import HomeCore

/// Explicit destructive-removal copy shown before `removeIntegration` can be
/// called. The confirmation names the integration, the cached-device
/// consequence and the sign-out-first behavior honestly.
struct IntegrationRemovalConfirmation: Equatable, Identifiable, Sendable {
    var integrationID: IntegrationID
    var integrationName: String

    var id: IntegrationID { integrationID }

    var title: String {
        "Remove \(integrationName)?"
    }

    var message: String {
        "Removing \(integrationName) deletes the integration and its cached devices from this iPad. HOMEos will try to sign out first; if remote sign-out fails, local removal still continues. This cannot be undone."
    }

    var confirmTitle: String {
        "Remove \(integrationName)"
    }
}

enum IntegrationRemovalConfirmationState: Equatable, Sendable {
    case idle
    case awaitingConfirmation(IntegrationRemovalConfirmation)
    case confirming(IntegrationRemovalConfirmation)

    var awaitingConfirmation: IntegrationRemovalConfirmation? {
        guard case .awaitingConfirmation(let confirmation) = self else { return nil }
        return confirmation
    }

    var activeConfirmation: IntegrationRemovalConfirmation? {
        switch self {
        case .idle:
            return nil
        case .awaitingConfirmation(let confirmation), .confirming(let confirmation):
            return confirmation
        }
    }
}

enum IntegrationRemovalConfirmationEvent: Equatable, Sendable {
    case requested(integrationID: IntegrationID, integrationName: String)
    case cancelled
    case confirmed
    case finished
}

/// Small pure state machine proving that destructive removal cannot move from
/// a request directly into backend work without an explicit confirmation step.
enum IntegrationRemovalConfirmationReducer {
    static func reduce(
        _ state: IntegrationRemovalConfirmationState,
        event: IntegrationRemovalConfirmationEvent
    ) -> IntegrationRemovalConfirmationState {
        switch event {
        case .requested(let integrationID, let integrationName):
            guard state == .idle else { return state }
            return .awaitingConfirmation(
                IntegrationRemovalConfirmation(
                    integrationID: integrationID,
                    integrationName: integrationName
                )
            )
        case .cancelled:
            guard case .awaitingConfirmation = state else { return state }
            return .idle
        case .confirmed:
            guard case .awaitingConfirmation(let confirmation) = state else { return state }
            return .confirming(confirmation)
        case .finished:
            return .idle
        }
    }
}

enum IntegrationOperationKind: Equatable, Sendable {
    case add
    case refresh
    case signOut
    case remove
    case startAfterSignIn
}

/// User-facing operation alert. Errors are classified by operation only; the
/// underlying adapter error is never interpolated into normal UI copy.
struct IntegrationOperationAlert: Equatable, Identifiable, Sendable {
    var id = UUID()
    var title: String
    var message: String

    init(operation: IntegrationOperationKind, integrationName: String) {
        switch operation {
        case .add:
            title = "Couldn't add \(integrationName)"
            message = "The integration may not have been added. Check the list and try again."
        case .refresh:
            title = "Couldn't refresh \(integrationName)"
            message = "The latest check didn't complete. Try again."
        case .signOut:
            title = "Couldn't sign out of \(integrationName)"
            message = "Some local sign-out state may have changed. Check the integration status and try again if needed."
        case .remove:
            title = "Couldn't remove \(integrationName)"
            message = "The integration may still be present. Check the list and try again."
        case .startAfterSignIn:
            title = "\(integrationName) is signed in"
            message = "HOMEos couldn't finish starting the integration. Try refreshing it."
        }
    }

    init(id: UUID = UUID(), title: String, message: String) {
        self.id = id
        self.title = title
        self.message = message
    }
}
