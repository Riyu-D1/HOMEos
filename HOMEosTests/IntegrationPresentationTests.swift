import Foundation
import Testing
import HomeCore
@testable import HOMEos

/// Presentation/copy coverage for integration health, sorting, action gating
/// and destructive-removal staging. These tests assert honesty constraints
/// without rendering or contacting services.
struct IntegrationPresentationTests {

    private func integration(_ kind: IntegrationKind, health: AdapterHealth = .notConfigured) -> IntegrationInstance {
        var instance = IntegrationAdapterFactory.makeInstance(kind: kind)
        instance.health = health
        return instance
    }

    @Test func emptyStateCopyAndAvailableAddKinds() {
        let state = IntegrationPresentationFactory.listViewState(
            integrations: [],
            healthByID: [:]
        )

        #expect(IntegrationCopy.emptyState == "No integrations are set up.")
        #expect(state.isEmpty)
        #expect(state.availableKinds == [.tapo, .hive, .ring])
    }

    @Test func integrationSortingUsesCanonicalKindOrder() {
        let unsorted = [integration(.ring), integration(.hive), integration(.tapo)]
        let state = IntegrationPresentationFactory.listViewState(
            integrations: unsorted,
            healthByID: [:]
        )

        #expect(state.rows.map(\.kind) == [.tapo, .hive, .ring])
        #expect(state.availableKinds.isEmpty)
    }

    @Test func readyCopyDoesNotClaimEveryDeviceIsOnline() {
        let presentation = IntegrationHealthCopyMapper.presentation(
            for: AdapterHealth(state: .ready),
            integrationName: "Ring",
            now: Date(timeIntervalSince1970: 1000)
        )

        #expect(presentation.title == "Ready")
        #expect(presentation.detail == "Ring is operating normally. This does not prove every device is online.")
        #expect(!presentation.detail.contains("Synced"))
        #expect(!presentation.detail.contains("all devices are online"))
        #expect(presentation.symbolName == "checkmark.circle.fill")
        #expect(presentation.tone == .success)
    }

    @Test func degradedCopyNamesAffectedCapabilitiesAndOmitsRawAdapterMessage() {
        let health = AdapterHealth(
            state: .degraded,
            message: "upstream failure token abc123 at https://example.invalid",
            affectedCapabilities: [.hotWater, .power, .power]
        )
        let presentation = IntegrationHealthCopyMapper.presentation(
            for: health,
            integrationName: "Hive",
            now: Date(timeIntervalSince1970: 1000)
        )

        #expect(presentation.title == "Degraded")
        #expect(presentation.detail == "Some Hive features are degraded. Affected: Power, Hot water.")
        #expect(!presentation.detail.contains("abc123"))
        #expect(!presentation.detail.contains("https://"))
        #expect(presentation.symbolName == "exclamationmark.triangle.fill")
        #expect(presentation.tone == .warning)
    }

    @Test func tapoPartialDiscoveryShowsSafePerDeviceIssues() {
        let issue = "192.0.2.30: authentication failed"
        let health = AdapterHealth(state: .degraded, message: "raw transport details", tapoDiscoveryIssues: [issue])
        let presentation = IntegrationHealthCopyMapper.presentation(for: health, integrationName: "Tapo")
        #expect(presentation.detail == issue)
        #expect(!presentation.detail.contains("raw transport"))
    }

    @Test func degradedCopyStatesUncertaintyWhenCapabilitiesAreNotSupplied() {
        let presentation = IntegrationHealthCopyMapper.presentation(
            for: AdapterHealth(state: .degraded, message: "opaque service failure"),
            integrationName: "Ring",
            now: Date(timeIntervalSince1970: 1000)
        )

        #expect(presentation.detail == "Ring reports a problem. HOMEos doesn't know which features are affected.")
        #expect(!presentation.detail.contains("opaque service failure"))
    }

    @Test func retryAndOfflineCopyAreExplicitWithoutColorOnlyMeaning() {
        let now = Date(timeIntervalSince1970: 1000)
        let offline = IntegrationHealthCopyMapper.presentation(
            for: AdapterHealth(state: .offline, retryAt: now.addingTimeInterval(90)),
            integrationName: "Tapo",
            now: now
        )
        #expect(offline.title == "Offline")
        #expect(offline.detail == "Tapo is offline. Cached device state may remain. HOMEos will try again in about 2 minutes.")
        #expect(offline.symbolName == "wifi.slash")
        #expect(offline.tone == .offline)

        let unsupported = IntegrationHealthCopyMapper.presentation(
            for: AdapterHealth(state: .unsupported),
            integrationName: "Tapo",
            now: now
        )
        #expect(unsupported.title == "Unsupported")
        #expect(unsupported.detail == "This Tapo integration or one of its features is unsupported in HOMEos.")
        #expect(unsupported.symbolName == "xmark.octagon.fill")
        #expect(unsupported.tone == .critical)
    }

    @Test func needsAuthenticationAndSetupCopyIncludeSignInActions() {
        let needsAuthentication = IntegrationHealthCopyMapper.presentation(
            for: AdapterHealth(state: .needsAuthentication),
            integrationName: "Hive"
        )
        #expect(needsAuthentication.title == "Sign in required")
        #expect(needsAuthentication.detail == "Sign in required for Hive.")
        #expect(needsAuthentication.actionTitle == "Sign in")
        #expect(needsAuthentication.symbolName == "key.fill")

        let notConfigured = IntegrationHealthCopyMapper.presentation(
            for: .notConfigured,
            integrationName: "Ring"
        )
        #expect(notConfigured.title == "Not set up")
        #expect(notConfigured.detail == "Set up Ring before HOMEos can use its devices.")
        #expect(notConfigured.actionTitle == "Set up Ring")
    }

    @Test func actionGatingSeparatesRefreshSignInSignOutAndRemoval() {
        let ring = integration(.ring)

        let notConfigured = IntegrationActionGating.availability(
            integration: ring,
            health: .notConfigured
        )
        #expect(!notConfigured.canRefresh)
        #expect(notConfigured.refreshDisabledReason == "Set up the integration before refreshing it.")
        #expect(notConfigured.canSignIn)
        #expect(!notConfigured.canSignOut)
        #expect(notConfigured.canRemove)

        let needsAuthentication = IntegrationActionGating.availability(
            integration: ring,
            health: AdapterHealth(state: .needsAuthentication)
        )
        #expect(!needsAuthentication.canRefresh)
        #expect(needsAuthentication.refreshDisabledReason == "Sign in before refreshing the integration.")
        #expect(needsAuthentication.canSignIn)
        #expect(needsAuthentication.canSignOut)
        #expect(needsAuthentication.canRemove)

        let ready = IntegrationActionGating.availability(
            integration: ring,
            health: AdapterHealth(state: .ready)
        )
        #expect(ready.canRefresh)
        #expect(!ready.canSignIn)
        #expect(ready.canSignOut)
        #expect(ready.canRemove)

        let offline = IntegrationActionGating.availability(
            integration: ring,
            health: AdapterHealth(state: .offline)
        )
        #expect(offline.canRefresh)

        let unsupported = IntegrationActionGating.availability(
            integration: ring,
            health: AdapterHealth(state: .unsupported)
        )
        #expect(!unsupported.canRefresh)
        #expect(unsupported.refreshDisabledReason == "This integration is unsupported in HOMEos.")

        let busy = IntegrationActionGating.availability(
            integration: ring,
            health: AdapterHealth(state: .ready),
            operationState: IntegrationOperationState(isRefreshing: true)
        )
        #expect(!busy.canRefresh)
        #expect(!busy.canSignIn)
        #expect(!busy.canSignOut)
        #expect(!busy.canRemove)

        let authenticating = IntegrationActionGating.availability(
            integration: ring,
            health: AdapterHealth(state: .ready),
            authenticationIsActive: true
        )
        #expect(!authenticating.canRefresh)
        #expect(!authenticating.canSignOut)
        #expect(!authenticating.canRemove)
    }

    @Test func destructiveRemovalRequiresConfirmationAndNamesConsequences() {
        var state = IntegrationRemovalConfirmationState.idle
        let id = IntegrationAdapterFactory.canonicalInstanceID(for: .ring)

        state = IntegrationRemovalConfirmationReducer.reduce(
            state,
            event: .requested(integrationID: id, integrationName: "Ring")
        )
        guard case .awaitingConfirmation(let confirmation) = state else {
            Issue.record("Expected removal confirmation to be staged")
            return
        }
        #expect(confirmation.title == "Remove Ring?")
        #expect(confirmation.message.contains("deletes the integration and its cached devices"))
        #expect(confirmation.message.contains("This cannot be undone."))
        #expect(confirmation.confirmTitle == "Remove Ring")

        state = IntegrationRemovalConfirmationReducer.reduce(state, event: .confirmed)
        guard case .confirming(let confirming) = state else {
            Issue.record("Expected confirming state after explicit confirmation")
            return
        }
        #expect(confirming.integrationID == id)

        state = IntegrationRemovalConfirmationReducer.reduce(state, event: .finished)
        #expect(state == .idle)
    }

    @Test func destructiveRemovalCanBeCancelledBeforeConfirmation() {
        let id = IntegrationAdapterFactory.canonicalInstanceID(for: .hive)
        var state = IntegrationRemovalConfirmationReducer.reduce(
            .idle,
            event: .requested(integrationID: id, integrationName: "Hive")
        )
        state = IntegrationRemovalConfirmationReducer.reduce(state, event: .cancelled)
        #expect(state == .idle)

        state = IntegrationRemovalConfirmationReducer.reduce(state, event: .confirmed)
        #expect(state == .idle)
    }
}
