import Combine
import Foundation
import HomeCore

/// Shell-side owner of device-local automation state for one open detail
/// surface. It resolves the adapter fresh for every operation so adapter
/// replacement after reauthentication never leaves writes going to a stale
/// object, performs one write at a time, and treats the reloaded snapshot —
/// never the write's return — as the confirmation of device truth.
///
/// The model is deliberately sheet-scoped: automation rules are read on
/// demand when the detail surface appears and are not part of polling device
/// state. `cancel()` on sheet dismissal stops any in-flight reload, but a
/// write already sent to the device is never claimed to be undone.
@MainActor
public final class DeviceAutomationModel: ObservableObject {
    public typealias AdapterResolver = (DeviceID) async throws -> any DeviceAutomationControllingAdapter

    public let deviceID: DeviceID

    @Published public private(set) var viewState = DeviceAutomationViewState()

    private let resolveAdapter: AdapterResolver
    private let now: () -> Date
    private var operationTask: Task<Void, Never>?
    private var loadGeneration = 0

    public init(
        deviceID: DeviceID,
        resolveAdapter: @escaping AdapterResolver,
        now: @escaping () -> Date = Date.init
    ) {
        self.deviceID = deviceID
        self.resolveAdapter = resolveAdapter
        self.now = now
    }

    deinit {
        operationTask?.cancel()
    }

    /// Reads the current rule snapshot. Repeated loads are generation-guarded
    /// so a slow earlier read cannot overwrite a fresher one.
    public func load() {
        loadGeneration += 1
        let generation = loadGeneration
        viewState.loadState = .loading
        viewState.operationErrorCopy = nil
        operationTask?.cancel()
        operationTask = Task { [weak self] in
            guard let self else { return }
            do {
                let adapter = try await self.resolveAdapter(self.deviceID)
                let snapshot = try await adapter.automationSnapshot(deviceID: self.deviceID)
                guard !Task.isCancelled, self.loadGeneration == generation else { return }
                self.viewState.loadState = .loaded(snapshot, at: self.now())
                self.viewState.isPerformingOperation = false
            } catch {
                guard !Task.isCancelled, self.loadGeneration == generation else { return }
                self.viewState.loadState = .failed(Self.loadErrorCopy)
                self.viewState.isPerformingOperation = false
            }
        }
    }

    /// Performs one committed write. Intents arriving while another write is
    /// in flight are dropped; the sections disable their controls in that
    /// state, so a drop means the control was never honestly tappable.
    public func perform(_ intent: DeviceAutomationIntent) {
        if case .refresh = intent {
            load()
            return
        }
        guard !viewState.isPerformingOperation else { return }
        viewState.isPerformingOperation = true
        viewState.operationErrorCopy = nil
        loadGeneration += 1
        let generation = loadGeneration
        operationTask?.cancel()
        operationTask = Task { [weak self] in
            guard let self else { return }
            do {
                let adapter = try await self.resolveAdapter(self.deviceID)
                try await self.execute(intent, adapter: adapter)
                guard !Task.isCancelled, self.loadGeneration == generation else { return }
                // The write returning is not proof of device state. Reload in
                // the same generation; success is confirmed only when the
                // reloaded snapshot renders.
                let snapshot = try await adapter.automationSnapshot(deviceID: self.deviceID)
                guard !Task.isCancelled, self.loadGeneration == generation else { return }
                self.viewState.loadState = .loaded(snapshot, at: self.now())
                self.viewState.isPerformingOperation = false
            } catch {
                guard !Task.isCancelled, self.loadGeneration == generation else { return }
                self.viewState.operationErrorCopy = Self.operationErrorCopy
                self.viewState.isPerformingOperation = false
                // The snapshot may still be the pre-write truth. A write that
                // failed after reaching the device is reconciled honestly on
                // the next explicit refresh rather than by guessing here.
                if self.snapshotLoadFailed {
                    self.viewState.loadState = .failed(Self.loadErrorCopy)
                }
            }
        }
    }

    public func clearOperationError() {
        viewState.operationErrorCopy = nil
    }

    public func cancel() {
        loadGeneration += 1
        operationTask?.cancel()
        operationTask = nil
    }

    private var snapshotLoadFailed: Bool {
        if case .failed = viewState.loadState { return true }
        return false
    }

    private func execute(
        _ intent: DeviceAutomationIntent,
        adapter: any DeviceAutomationControllingAdapter
    ) async throws {
        switch intent {
        case .refresh:
            break
        case .saveScheduleRule(let rule):
            if rule.id == nil {
                _ = try await adapter.addScheduleRule(rule, deviceID: deviceID)
            } else {
                try await adapter.editScheduleRule(rule, deviceID: deviceID)
            }
        case .setScheduleRuleEnabled(let id, let isEnabled):
            guard let rule = viewState.snapshot?.schedule?.rules.first(where: { $0.id == id }) else {
                throw DeviceAutomationModelError.ruleNoLongerPresent
            }
            var updated = rule
            updated.isEnabled = isEnabled
            try await adapter.editScheduleRule(updated, deviceID: deviceID)
        case .removeScheduleRule(let id):
            try await adapter.removeScheduleRules(ids: [id], deviceID: deviceID)
        case .setScheduleMasterEnabled(let enabled):
            try await adapter.setScheduleEnabled(enabled, deviceID: deviceID)
        case .replaceCountdownTimer(let delaySeconds, let turnOn):
            _ = try await adapter.replaceCountdownTimer(
                delaySeconds: delaySeconds,
                desiredStates: ["on": .bool(turnOn)],
                deviceID: deviceID
            )
        case .cancelCountdownTimer(let id):
            try await adapter.removeCountdownTimers(ids: [id], deviceID: deviceID)
        case .saveAwayModeRule(let rule):
            if rule.id == nil {
                _ = try await adapter.addAwayModeRule(rule, deviceID: deviceID)
            } else {
                try await adapter.editAwayModeRule(rule, deviceID: deviceID)
            }
        case .setAwayModeRuleEnabled(let id, let isEnabled):
            guard let rule = viewState.snapshot?.awayMode?.rules.first(where: { $0.id == id }) else {
                throw DeviceAutomationModelError.ruleNoLongerPresent
            }
            var updated = rule
            updated.isEnabled = isEnabled
            try await adapter.editAwayModeRule(updated, deviceID: deviceID)
        case .removeAwayModeRule(let id):
            try await adapter.removeAwayModeRules(ids: [id], deviceID: deviceID)
        case .setAwayModeMasterEnabled(let enabled):
            try await adapter.setAwayModeEnabled(enabled, deviceID: deviceID)
        }
    }

    /// Concise copy only: underlying errors are diagnostic data and can carry
    /// transport detail that does not belong in a banner.
    public static let loadErrorCopy = "Couldn’t read this device’s automation rules. Check the device connection, then try again."
    public static let operationErrorCopy = "Couldn’t confirm that change. Check the device before trying again."
}

public enum DeviceAutomationModelError: Error, Equatable {
    /// The rule was removed or changed by another client between loading the
    /// snapshot and the user's edit. Reloading is the honest recovery.
    case ruleNoLongerPresent
}
