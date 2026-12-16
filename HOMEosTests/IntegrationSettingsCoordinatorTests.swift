import Combine
import Foundation
import Testing
import HomeCore
@testable import HOMEos

/// Coordinator coverage using scripted fake backend continuations. These tests
/// never contact Tapo, Hive, Ring or any network service, and all credential-
/// shaped strings are dummy test values.
struct IntegrationSettingsCoordinatorTests {

    private func integration(_ kind: IntegrationKind, health: AdapterHealth = .notConfigured) -> IntegrationInstance {
        var instance = IntegrationAdapterFactory.makeInstance(kind: kind)
        instance.health = health
        return instance
    }

    @MainActor @Test func addIntegrationConfiguresAndStartsSetupAuthentication() async {
        let backend = FakeIntegrationSettingsBackend()
        let coordinator = IntegrationSettingsCoordinator(backend: backend)
        await coordinator.reload()

        #expect(coordinator.listViewState.isEmpty)
        await coordinator.addIntegration(kind: .tapo)

        let configureCalls = await backend.configureCalls
        #expect(configureCalls == [.tapo])
        #expect(coordinator.integrations.count == 1)
        #expect(coordinator.activeAuthentication?.kind == .tapo)
        #expect(coordinator.activeAuthentication?.phase == .credentialEntry(prompt: nil))
        #expect(!coordinator.secretStore.occupancy.hasAnySecret)
        #expect(!coordinator.listViewState.availableKinds.contains(.tapo))
    }

    @MainActor @Test func usernamePasswordStartUsesBeginAuthenticationAndClearsSecret() async {
        let instance = integration(.hive)
        let backend = FakeIntegrationSettingsBackend(
            integrations: [instance],
            health: [instance.id: instance.health]
        )
        let coordinator = IntegrationSettingsCoordinator(backend: backend)
        await coordinator.reload()

        coordinator.startAuthentication(for: instance.id)
        coordinator.updateAuthenticationUsername("hive@example.invalid")
        coordinator.secretStore.setSecret("dummy-hive-password", for: .password)
        #expect(coordinator.canSubmitAuthenticationCredentials)

        await coordinator.submitAuthenticationCredentials()

        let beginInputs = await backend.beginInputs
        #expect(beginInputs == [.usernamePassword(username: "hive@example.invalid", password: "dummy-hive-password")])
        #expect(coordinator.activeAuthentication?.phase == .authenticated)
        #expect(!coordinator.secretStore.occupancy.hasAnySecret)
    }

    @MainActor @Test func typingIntoASecretFieldRepublishesSoSignInEnables() async {
        let instance = integration(.ring)
        let backend = FakeIntegrationSettingsBackend(integrations: [instance], health: [instance.id: instance.health])
        let coordinator = IntegrationSettingsCoordinator(backend: backend)
        await coordinator.reload()
        coordinator.startAuthentication(for: instance.id)
        coordinator.updateAuthenticationUsername("ring@example.invalid")
        #expect(!coordinator.canSubmitAuthenticationCredentials)

        var changes = 0
        let subscription = coordinator.objectWillChange.sink { changes += 1 }
        let password = coordinator.authenticationSecretBinding(for: .password)
        password.wrappedValue = "d"
        #expect(changes == 1)
        password.wrappedValue = "du"
        #expect(changes == 1, "only empty/non-empty transitions republish")
        #expect(coordinator.canSubmitAuthenticationCredentials)
        password.wrappedValue = ""
        #expect(changes == 2)
        #expect(!coordinator.canSubmitAuthenticationCredentials)
        subscription.cancel()
    }

    @MainActor @Test func successfulAuthenticationStartsIntegrationAndKeepsHealthSeparate() async {
        let instance = integration(.ring)
        let backend = FakeIntegrationSettingsBackend(
            integrations: [instance],
            health: [instance.id: instance.health]
        )
        let coordinator = IntegrationSettingsCoordinator(backend: backend)
        await coordinator.reload()

        coordinator.startAuthentication(for: instance.id)
        coordinator.updateAuthenticationUsername("ring@example.invalid")
        coordinator.secretStore.setSecret("dummy-ring-password", for: .password)
        await coordinator.submitAuthenticationCredentials()

        let startCalls = await backend.startCalls
        #expect(startCalls == [instance.id])
        #expect(coordinator.activeAuthentication?.phase == .authenticated)
        #expect(coordinator.activeAuthentication?.statusCopy == "Ring is signed in.")
        #expect(coordinator.adapterHealth[instance.id]?.state == .ready)
        #expect(coordinator.authenticationStates[instance.id]?.phase == .authenticated)
        #expect(coordinator.detailViewState(for: instance.id)?.health.title == "Ready")
    }

    @MainActor @Test func oneTimeCodeAppearsOnlyAfterBackendContinuationAndClearsCode() async {
        let instance = integration(.ring)
        let backend = FakeIntegrationSettingsBackend(
            integrations: [instance],
            health: [instance.id: instance.health],
            beginContinuations: [.needsOneTimeCode(prompt: "Enter the Ring verification code")],
            continueContinuations: [.authenticated]
        )
        let coordinator = IntegrationSettingsCoordinator(backend: backend)
        await coordinator.reload()

        coordinator.startAuthentication(for: instance.id)
        #expect(coordinator.activeAuthentication?.phase.showsOneTimeCodeEntry == false)
        coordinator.updateAuthenticationUsername("ring@example.invalid")
        coordinator.secretStore.setSecret("dummy-ring-password", for: .password)
        await coordinator.submitAuthenticationCredentials()

        #expect(coordinator.activeAuthentication?.phase == .needsOneTimeCode(prompt: "Enter the Ring verification code"))
        #expect(coordinator.activeAuthentication?.phase.showsOneTimeCodeEntry == true)
        #expect(!coordinator.secretStore.occupancy.hasPassword)

        coordinator.secretStore.setSecret("123456", for: .oneTimeCode)
        #expect(coordinator.canSubmitOneTimeCode)
        await coordinator.submitOneTimeCode()

        let continueInputs = await backend.continueInputs
        #expect(continueInputs == [.oneTimeCode("123456")])
        #expect(coordinator.activeAuthentication?.phase == .authenticated)
        #expect(!coordinator.secretStore.occupancy.hasOneTimeCode)
    }

    @MainActor @Test func ringRefreshTokenSelectionUsesRefreshTokenInput() async {
        let instance = integration(.ring)
        let backend = FakeIntegrationSettingsBackend(
            integrations: [instance],
            health: [instance.id: instance.health]
        )
        let coordinator = IntegrationSettingsCoordinator(backend: backend)
        await coordinator.reload()

        coordinator.startAuthentication(for: instance.id, method: .refreshToken)
        #expect(coordinator.activeAuthentication?.method == .refreshToken)
        #expect(coordinator.activeAuthentication?.statusCopy == "Enter a current Ring refresh token.")
        coordinator.secretStore.setSecret("dummy-ring-refresh-token", for: .refreshToken)
        #expect(coordinator.canSubmitAuthenticationCredentials)

        await coordinator.submitAuthenticationCredentials()

        let beginInputs = await backend.beginInputs
        #expect(beginInputs == [.refreshToken("dummy-ring-refresh-token")])
        #expect(coordinator.activeAuthentication?.phase == .authenticated)
        #expect(!coordinator.secretStore.occupancy.hasRefreshToken)
    }

    @MainActor @Test func authenticationFailureIsSanitizedAndDoesNotEchoSecrets() async {
        let instance = integration(.ring)
        let backend = FakeIntegrationSettingsBackend(
            integrations: [instance],
            health: [instance.id: instance.health],
            beginContinuations: [
                .failed(message: "authentication failed because password s3cret-pass token refresh-s3cret at https://ring.example.invalid")
            ]
        )
        let coordinator = IntegrationSettingsCoordinator(backend: backend)
        await coordinator.reload()

        coordinator.startAuthentication(for: instance.id)
        coordinator.updateAuthenticationUsername("ring@example.invalid")
        coordinator.secretStore.setSecret("s3cret-pass", for: .password)
        await coordinator.submitAuthenticationCredentials()

        #expect(coordinator.activeAuthentication?.phase == .failed(message: "The Ring username or password wasn't accepted. Check the details and try again."))
        let stateDescription = String(describing: coordinator.activeAuthentication)
        #expect(!stateDescription.contains("s3cret-pass"))
        #expect(!stateDescription.contains("refresh-s3cret"))
        #expect(!stateDescription.contains("https://"))
        #expect(!coordinator.secretStore.occupancy.hasAnySecret)
    }

    @MainActor @Test func activeAuthenticationFlowCannotBeSilentlyReplaced() async {
        let hive = integration(.hive)
        let ring = integration(.ring)
        let backend = FakeIntegrationSettingsBackend(
            integrations: [hive, ring],
            health: [hive.id: hive.health, ring.id: ring.health],
            beginContinuations: [.authenticated, .authenticated],
            continueContinuations: [.authenticated]
        )
        let coordinator = IntegrationSettingsCoordinator(backend: backend)
        await coordinator.reload()

        coordinator.startAuthentication(for: hive.id)
        coordinator.startAuthentication(for: ring.id)

        #expect(coordinator.activeAuthentication?.integrationID == hive.id)
    }

    @MainActor @Test func cancellationOfStartedFlowCallsBackendAndClearsSecrets() async {
        let instance = integration(.hive)
        let backend = FakeIntegrationSettingsBackend(
            integrations: [instance],
            health: [instance.id: instance.health],
            beginContinuations: [.needsOneTimeCode(prompt: "Enter the Hive verification code")]
        )
        let coordinator = IntegrationSettingsCoordinator(backend: backend)
        await coordinator.reload()

        coordinator.startAuthentication(for: instance.id)
        coordinator.updateAuthenticationUsername("hive@example.invalid")
        coordinator.secretStore.setSecret("dummy-hive-password", for: .password)
        await coordinator.submitAuthenticationCredentials()
        #expect(coordinator.activeAuthentication?.phase.acceptsOneTimeCodeSubmission == true)

        coordinator.secretStore.setSecret("123456", for: .oneTimeCode)
        await coordinator.cancelAuthentication()

        let cancelCalls = await backend.cancelAuthenticationCalls
        #expect(cancelCalls == [instance.id])
        #expect(coordinator.activeAuthentication == nil)
        #expect(coordinator.authenticationStates[instance.id]?.phase == .cancelled)
        #expect(coordinator.authenticationStates[instance.id]?.statusCopy == "Sign-in cancelled.")
        #expect(!coordinator.secretStore.occupancy.hasAnySecret)
    }

    @MainActor @Test func cancellationBeforeFirstSubmissionIsLocalAndDoesNotDisturbBackendHealth() async {
        let ready = AdapterHealth(state: .ready)
        let instance = integration(.hive, health: ready)
        let backend = FakeIntegrationSettingsBackend(
            integrations: [instance],
            health: [instance.id: ready]
        )
        let coordinator = IntegrationSettingsCoordinator(backend: backend)
        await coordinator.reload()

        coordinator.startAuthentication(for: instance.id)
        coordinator.secretStore.setSecret("dummy-hive-password", for: .password)
        await coordinator.cancelAuthentication()

        let cancelCalls = await backend.cancelAuthenticationCalls
        #expect(cancelCalls.isEmpty)
        #expect(coordinator.activeAuthentication == nil)
        #expect(coordinator.authenticationStates[instance.id]?.phase == .cancelled)
        #expect(!coordinator.secretStore.occupancy.hasAnySecret)
        #expect(coordinator.adapterHealth[instance.id]?.state == .ready)
    }

    @MainActor @Test func refreshIsBlockedUntilAuthenticationNeedIsResolved() async {
        let needsAuthentication = AdapterHealth(state: .needsAuthentication)
        let instance = integration(.hive, health: needsAuthentication)
        let backend = FakeIntegrationSettingsBackend(
            integrations: [instance],
            health: [instance.id: needsAuthentication]
        )
        let coordinator = IntegrationSettingsCoordinator(backend: backend)
        await coordinator.reload()

        await coordinator.refreshIntegration(id: instance.id)
        var refreshCalls = await backend.refreshCalls
        #expect(refreshCalls.isEmpty)
        #expect(coordinator.detailViewState(for: instance.id)?.actionAvailability.canSignIn == true)
        #expect(coordinator.detailViewState(for: instance.id)?.actionAvailability.canRefresh == false)

        await backend.setHealth(AdapterHealth(state: .ready), for: instance.id)
        await coordinator.reload()
        await coordinator.refreshIntegration(id: instance.id)
        refreshCalls = await backend.refreshCalls
        #expect(refreshCalls == [instance.id])
    }

    @MainActor @Test func refreshFailureCopyDoesNotExposeAdapterErrorText() async {
        let instance = integration(.tapo, health: AdapterHealth(state: .ready))
        let backend = FakeIntegrationSettingsBackend(
            integrations: [instance],
            health: [instance.id: AdapterHealth(state: .ready)]
        )
        await backend.setRefreshFailure(.network("token refresh-s3cret at https://tapo.example.invalid"))
        let coordinator = IntegrationSettingsCoordinator(backend: backend)
        await coordinator.reload()

        await coordinator.refreshIntegration(id: instance.id)

        let alert = coordinator.operationAlert
        #expect(alert?.title == "Couldn't refresh Tapo")
        #expect(alert?.message == "The latest check didn't complete. Try again.")
        #expect(!String(describing: alert).contains("refresh-s3cret"))
        #expect(!String(describing: alert).contains("https://"))
    }

    @MainActor @Test func signOutIsGatedForConfiguredCredentialStates() async {
        let instance = integration(.hive)
        let backend = FakeIntegrationSettingsBackend(
            integrations: [instance],
            health: [instance.id: instance.health]
        )
        let coordinator = IntegrationSettingsCoordinator(backend: backend)
        await coordinator.reload()

        await coordinator.signOutIntegration(id: instance.id)
        var signOutCalls = await backend.signOutCalls
        #expect(signOutCalls.isEmpty)

        await backend.setHealth(AdapterHealth(state: .ready), for: instance.id)
        await coordinator.reload()
        await coordinator.signOutIntegration(id: instance.id)
        signOutCalls = await backend.signOutCalls
        #expect(signOutCalls == [instance.id])
        #expect(coordinator.adapterHealth[instance.id]?.state == .notConfigured)
    }

    @MainActor @Test func removalDoesNotRunUntilExplicitConfirmation() async {
        let ready = AdapterHealth(state: .ready)
        let instance = integration(.ring, health: ready)
        let backend = FakeIntegrationSettingsBackend(
            integrations: [instance],
            health: [instance.id: ready]
        )
        let coordinator = IntegrationSettingsCoordinator(backend: backend)
        await coordinator.reload()

        await coordinator.confirmRemoveIntegration()
        var removeCalls = await backend.removeCalls
        #expect(removeCalls.isEmpty)

        coordinator.requestRemoveIntegration(id: instance.id)
        guard case .awaitingConfirmation(let confirmation) = coordinator.removalConfirmationState else {
            Issue.record("Expected removal confirmation to be staged")
            return
        }
        #expect(confirmation.integrationName == "Ring")
        #expect(confirmation.message.contains("deletes the integration and its cached devices"))
        removeCalls = await backend.removeCalls
        #expect(removeCalls.isEmpty)

        await coordinator.confirmRemoveIntegration()
        removeCalls = await backend.removeCalls
        #expect(removeCalls == [instance.id])
        #expect(coordinator.integrations.isEmpty)
        #expect(coordinator.removalConfirmationState == .idle)
    }

    @MainActor @Test func cancelledRemovalConfirmationDoesNotRemoveIntegration() async {
        let ready = AdapterHealth(state: .ready)
        let instance = integration(.tapo, health: ready)
        let backend = FakeIntegrationSettingsBackend(
            integrations: [instance],
            health: [instance.id: ready]
        )
        let coordinator = IntegrationSettingsCoordinator(backend: backend)
        await coordinator.reload()

        coordinator.requestRemoveIntegration(id: instance.id)
        coordinator.cancelRemoveIntegration()
        await coordinator.confirmRemoveIntegration()

        let removeCalls = await backend.removeCalls
        #expect(removeCalls.isEmpty)
        #expect(coordinator.integrations.count == 1)
        #expect(coordinator.removalConfirmationState == .idle)
    }
}
