import SwiftUI
import HomeAppCore
import HomeCore
import Security
import Darwin

@main
struct HOMEosApp: App {
    @StateObject private var model = HOMEosAppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ZStack {
                if CommandLine.arguments.contains("--sample-sign-in-preview") {
                    SampleSignInPreview()
                } else if let shellModel = model.shellModel {
                    let diagnostics = DiagnosticsView(
                        controller: model.controller,
                        startupMessage: model.startupMessage,
                        startupError: model.startupError,
                        isActive: scenePhase == .active
                    )
                    if model.usesSampleUI {
                        ShellRootView(
                            shellModel: model.sampleShellModel,
                            startupMessage: model.startupMessage,
                            startupError: model.startupError,
                            integrationSettingsCoordinator: nil,
                            hiveScheduleCoordinator: model.sampleHiveScheduleCoordinator,
                            askHomeCoordinator: model.sampleAskHomeCoordinator,
                            ringMediaCoordinator: model.sampleRingMediaCoordinator,
                            aiProviderSettingsContent: nil,
                            diagnosticsContent: diagnostics,
                            kioskAmbientEnabled: CommandLine.arguments.contains("--kiosk-ambient")
                        )
                        .environment(\.ringLiveViewCoordinator, model.sampleRingLiveViewCoordinator)
                    } else if let integrationSettingsCoordinator = model.integrationSettingsCoordinator,
                              let hiveScheduleCoordinator = model.hiveScheduleCoordinator,
                              let askHomeCoordinator = model.askHomeCoordinator,
                              let ringMediaCoordinator = model.ringMediaCoordinator,
                              let aiProviderSettingsCoordinator = model.aiProviderSettingsCoordinator {
                        LiveShellRootContainer(
                            shellModel: shellModel,
                            startupMessage: model.startupMessage,
                            startupError: model.startupError,
                            integrationSettingsCoordinator: integrationSettingsCoordinator,
                            hiveScheduleCoordinator: hiveScheduleCoordinator,
                            askHomeCoordinator: askHomeCoordinator,
                            ringMediaCoordinator: ringMediaCoordinator,
                            aiProviderSettingsCoordinator: aiProviderSettingsCoordinator,
                            diagnosticsContent: diagnostics
                        )
                        .environment(\.ringLiveViewCoordinator, model.ringLiveViewCoordinator)
                    } else {
                        StartupView(startupError: model.startupError)
                    }
                } else if model.startupError != nil {
                    // Startup failure is exactly the advanced diagnostic case:
                    // preserve the pre-shell diagnostic fallback instead of
                    // trapping the user behind an unreachable Settings link.
                    DiagnosticsView(
                        controller: model.controller,
                        startupMessage: model.startupMessage,
                        startupError: model.startupError,
                        isActive: scenePhase == .active
                    )
                } else {
                    StartupView(startupError: model.startupError)
                }
            }
            .onChange(of: scenePhase) { newPhase in
                switch newPhase {
                case .active:
                    model.applicationDidEnterForeground()
                case .background:
                    model.applicationDidEnterBackground()
                case .inactive:
                    break
                @unknown default:
                    break
                }
            }
        }
    }
}

@MainActor
final class HOMEosAppModel: ObservableObject {
    @Published private(set) var controller: HomeController?
    @Published private(set) var store: HomeStore?
    @Published private(set) var shellModel: HomeStoreShellModel?
    @Published private(set) var integrationSettingsCoordinator: IntegrationSettingsCoordinator?
    @Published private(set) var hiveScheduleCoordinator: HiveScheduleCoordinator?
    @Published private(set) var askHomeCoordinator: AskHomeCoordinator?
    @Published private(set) var ringMediaCoordinator: RingMediaCoordinator?
    /// Nil when the Ring live-view feature flag is off.
    private(set) var ringLiveViewCoordinator: RingLiveViewCoordinator?
    @Published private(set) var aiProviderSettingsCoordinator: AIProviderSettingsCoordinator?
    @Published private(set) var startupMessage: String?
    @Published private(set) var startupError: String?

    let usesSampleUI = CommandLine.arguments.contains("--sample-ui")
    lazy var sampleShellModel = SampleShellModel()
    lazy var sampleAskHomeCoordinator = AskHomeCoordinator(operations: .readOnlySample())
    /// Deterministic sample schedules are explicitly read-only. The sample
    /// backend never imitates or records a destructive replacement write.
    lazy var sampleHiveScheduleCoordinator = HiveScheduleCoordinator(
        backend: SampleHiveScheduleBackend(),
        readOnly: true,
        readOnlyNotice: "Sample Hive schedule data is read-only; no schedule replacement is sent or imitated.",
        dateProvider: { ShellSampleData.generatedAt },
        stateProvenanceCopy: "Sample fixture data is not live Hive state and does not update continuously."
    )
    lazy var sampleRingMediaCoordinator = RingMediaCoordinator.disabled()
    /// Shows the real live-view panel in sample captures. Start fails closed
    /// and does not open a Ring socket.
    lazy var sampleRingLiveViewCoordinator = RingLiveViewCoordinator(tickets: SampleRingLiveTicketSource())

    private var startupTask: Task<Void, Never>?
    private var lifecycleTask: Task<Void, Never>?
    private var isInForeground = true

    init() {
        startupTask = Task { [weak self] in
            guard let self else { return }
            await self.startBackend()
        }
    }

    func applicationDidEnterForeground() {
        isInForeground = true
        enqueueLifecycleTransition(foreground: true)
    }

    func applicationDidEnterBackground() {
        isInForeground = false
        enqueueLifecycleTransition(foreground: false)
    }

    private func enqueueLifecycleTransition(foreground: Bool) {
        let previous = lifecycleTask
        lifecycleTask = Task { [weak self] in
            await previous?.value
            guard let self, let store = self.store else { return }
            if foreground {
                await store.applicationDidEnterForeground()
                ringMediaCoordinator?.resumeVisibleMedia()
            } else {
                ringLiveViewCoordinator?.stop()
                await ringMediaCoordinator?.clearInMemoryMedia()
                await store.applicationDidEnterBackground()
            }
        }
    }

    private func startBackend() async {
        do {
            let controller = try await HomeController.makeDefault()
            try await controller.start()

            // Exactly one app-wide store is created against the one controller.
            // `store.start()` subscribes before its initial authoritative reads;
            // only after that ordering is established does the shell model copy
            // snapshots for presentation.
            let store = HomeStore(controller: controller)
            await store.start()
            let shellModel = HomeStoreShellModel(store: store)

            // Exactly one live integrations coordinator, one Hive-schedule
            // coordinator, one Ask coordinator and one AI-provider settings
            // coordinator are owned beside the app-wide store. Each adapts the
            // same live controller through its narrow interface; views never
            // receive adapters, persistence, credentials or a provider object
            // directly.
            var integrationBackend: any IntegrationSettingsBackend = HomeControllerIntegrationSettingsBackend(controller: controller)
            #if DEBUG
            if CommandLine.arguments.contains("--ui-test-scripted-auth") {
                integrationBackend = UITestScriptedAuthenticationBackend(base: integrationBackend)
            }
            #endif
            let integrationSettingsCoordinator = IntegrationSettingsCoordinator(backend: integrationBackend)
            let hiveScheduleCoordinator = HiveScheduleCoordinator(
                backend: HomeControllerHiveScheduleBackend(controller: controller)
            )
            let askHomeCoordinator = AskHomeCoordinator(
                operations: .live(
                    controller: controller,
                    commandExecutor: store.makeExternallyApprovedCommandExecutor()
                )
            )
            let aiProviderSettingsCoordinator = AIProviderSettingsCoordinator(
                backend: HomeControllerAIProviderSettingsBackend(controller: controller)
            )
            // One app-wide narrow Ring media boundary. It uses only the three
            // documented adapter-specific helpers through HomeController lookup;
            // views receive this coordinator/value state, never the adapter.
            let ringMediaCoordinator = RingMediaCoordinator(
                service: RingMediaService(
                    backend: HomeControllerRingMediaBackend(controller: controller)
                )
            )

            self.controller = controller
            self.store = store
            self.shellModel = shellModel
            self.integrationSettingsCoordinator = integrationSettingsCoordinator
            self.hiveScheduleCoordinator = hiveScheduleCoordinator
            self.askHomeCoordinator = askHomeCoordinator
            self.ringMediaCoordinator = ringMediaCoordinator
            self.ringLiveViewCoordinator = RingLiveViewFeature.isEnabled
                ? RingLiveViewCoordinator(tickets: HomeControllerRingMediaBackend(controller: controller))
                : nil
            self.aiProviderSettingsCoordinator = aiProviderSettingsCoordinator

            enqueueLifecycleTransition(foreground: isInForeground)
            let initialLifecycleTask = lifecycleTask
            await initialLifecycleTask?.value
            let smokeMessage = try await runSecuritySmokeChecks(controller: controller)
            startupMessage = "startup \(smokeMessage)"
            if CommandLine.arguments.contains("--self-test-and-exit") {
                writeSelfTestResult("HOMEOS_SIMULATOR_TEST: PASS")
                print("HOMEOS_SIMULATOR_TEST: PASS")
                fflush(stdout)
                exit(0)
            }
        } catch {
            startupError = error.localizedDescription
            if CommandLine.arguments.contains("--self-test-and-exit") {
                let result = "HOMEOS_SIMULATOR_TEST: FAIL \(String(reflecting: error))"
                writeSelfTestResult(result)
                print(result)
                fflush(stdout)
                exit(1)
            }
        }
    }

    private func writeSelfTestResult(_ result: String) {
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        try? result.write(to: documents.appendingPathComponent("self-test-result.txt"), atomically: true, encoding: .utf8)
    }

    private func runSecuritySmokeChecks(controller: HomeController) async throws -> String {
        let homeCount = await controller.homes().count
        let credentialKey = CredentialKey(rawValue: "diagnostics.\(UUID().uuidString)")
        let credentials = KeychainCredentialStore(service: "ai.homeos.diagnostics")
        try await credentials.setSecret(Data("first".utf8), for: credentialKey)
        let first = try await credentials.secret(for: credentialKey)
        try await credentials.setSecret(Data("second".utf8), for: credentialKey)
        let second = try await credentials.secret(for: credentialKey)
        try await credentials.setSecret(nil, for: credentialKey)
        let deleted = try await credentials.secret(for: credentialKey)
        guard first == Data("first".utf8), second == Data("second".utf8), deleted == nil else {
            throw HomeCoreError.persistence("Keychain round trip failed")
        }

        var keyError: Unmanaged<CFError>?
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits as String: 1024,
            kSecAttrIsPermanent as String: false
        ]
        guard let privateKey = SecKeyCreateRandomKey(attributes as CFDictionary, &keyError),
              SecKeyCopyPublicKey(privateKey) != nil else {
            throw keyError?.takeRetainedValue() ?? HomeCoreError.persistence("Security RSA key generation failed")
        }
        return "HomeCore started with \(homeCount) home; Keychain and Security checks passed"
    }
}
