import Foundation
import HomeCore
@testable import HOMEos

/// In-memory backend double for hosted AI-provider-settings tests. It records
/// write shapes, including deliberately dummy key strings, but never contacts
/// an AI provider, network service, persistence store or Keychain.
actor FakeAIProviderSettingsBackend: AIProviderSettingsBackend {
    struct RecordedKeyWrite: Equatable, Sendable {
        var providerKind: AIProviderKind
        var apiKey: String?
    }

    enum RecordedOperation: Equatable, Sendable {
        case updateSettings(AIProviderSettings)
        case writeKey(RecordedKeyWrite)
    }

    private var configuration: AIProviderConfiguration
    private var loadFailure: HomeCoreError?
    private var updateFailure: HomeCoreError?
    private var keyWriteFailure: HomeCoreError?
    private var pauseNextUpdate = false
    private var pausedUpdateContinuation: CheckedContinuation<Void, Never>?

    private(set) var loadCallCount = 0
    private(set) var updatedSettings: [AIProviderSettings] = []
    private(set) var keyWrites: [RecordedKeyWrite] = []
    private(set) var operations: [RecordedOperation] = []

    init(configuration: AIProviderConfiguration = AIProviderConfiguration(settings: AIProviderSettings())) {
        self.configuration = configuration
    }

    func configurationSnapshot() -> AIProviderConfiguration {
        configuration
    }

    func setLoadFailure(_ error: HomeCoreError?) {
        loadFailure = error
    }

    func setUpdateFailure(_ error: HomeCoreError?) {
        updateFailure = error
    }

    func setKeyWriteFailure(_ error: HomeCoreError?) {
        keyWriteFailure = error
    }

    func pauseNextSettingsUpdate() {
        pauseNextUpdate = true
    }

    func releasePausedSettingsUpdate() {
        pausedUpdateContinuation?.resume()
        pausedUpdateContinuation = nil
    }

    func aiProviderConfiguration() async throws -> AIProviderConfiguration {
        loadCallCount += 1
        if let loadFailure { throw loadFailure }
        return configuration
    }

    func updateAIProviderSettings(_ settings: AIProviderSettings) async throws {
        updatedSettings.append(settings)
        operations.append(.updateSettings(settings))
        if pauseNextUpdate {
            pauseNextUpdate = false
            await withCheckedContinuation { continuation in
                pausedUpdateContinuation = continuation
            }
        }
        if let updateFailure { throw updateFailure }
        configuration.settings = settings
    }

    func setAIProviderAPIKey(_ apiKey: String?, for providerKind: AIProviderKind) async throws {
        let write = RecordedKeyWrite(providerKind: providerKind, apiKey: apiKey)
        keyWrites.append(write)
        operations.append(.writeKey(write))
        if let keyWriteFailure { throw keyWriteFailure }
        let occupied = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        switch providerKind {
        case .openAICompatible:
            configuration.hasOpenAIAPIKey = occupied
        case .anthropic:
            configuration.hasAnthropicAPIKey = occupied
        }
    }
}
