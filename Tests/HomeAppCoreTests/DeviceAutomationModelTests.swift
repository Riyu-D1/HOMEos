import Foundation
import HomeCore
import Testing
@testable import HomeAppCore

/// Minimal in-memory automation adapter. It implements only the base adapter
/// contract plus `DeviceAutomationControllingAdapter`, mirroring device
/// semantics: ids are device-assigned, edits replace whole rules and reads
/// reflect writes immediately.
actor FakeAutomationAdapter: DeviceAutomationControllingAdapter {
    let integrationID: IntegrationID = "fake"
    let kind: IntegrationKind = .tapo

    private let events = AdapterEventBroadcaster()
    private let health = AdapterHealthBroadcaster(initial: AdapterHealth(state: .ready))

    var scheduleRules: [DeviceScheduleRule]
    var countdownRules: [DeviceCountdownRule]
    var awayModeRules: [DeviceAwayModeRule]
    /// 0-based indices of automation method calls that should throw. This
    /// models transport failures precisely enough to distinguish a failing
    /// write from a failing post-write reload.
    var failOnCalls: Set<Int> = []
    private var callCount = 0
    private var nextID = 100
    private(set) var snapshotReads = 0

    init(
        scheduleRules: [DeviceScheduleRule] = [],
        countdownRules: [DeviceCountdownRule] = [],
        awayModeRules: [DeviceAwayModeRule] = []
    ) {
        self.scheduleRules = scheduleRules
        self.countdownRules = countdownRules
        self.awayModeRules = awayModeRules
    }

    // MARK: base contract (unused)

    var isStarted: Bool { false }
    var healthSnapshot: AdapterHealth { AdapterHealth(state: .ready) }

    func start() async throws {}
    func stop() async {}
    func discoverDevices() async throws -> [Device] { [] }
    func refreshAll() async throws {}
    func refresh(deviceID: DeviceID) async throws {}
    func execute(_ command: DeviceCommand, on deviceID: DeviceID) async throws -> CommandResult {
        throw HomeCoreError.unsupported("fake")
    }
    nonisolated func eventStream() -> AsyncStream<AdapterEvent> { events.stream() }
    nonisolated func healthStream() -> AsyncStream<AdapterHealth> { health.stream() }

    // MARK: automation

    private func throwIfFailing() throws {
        let call = callCount
        callCount += 1
        if failOnCalls.contains(call) {
            throw HomeCoreError.network("fake transport failure")
        }
    }

    func automationSnapshot(deviceID: DeviceID) async throws -> DeviceAutomationSnapshot {
        try throwIfFailing()
        snapshotReads += 1
        return DeviceAutomationSnapshot(
            schedule: DeviceScheduleRuleList(isEnabled: true, maximumRules: 32, rules: scheduleRules),
            countdown: DeviceCountdownRuleList(isEnabled: true, maximumRules: 1, rules: countdownRules),
            awayMode: DeviceAwayModeRuleList(isEnabled: true, maximumRules: 1, rules: awayModeRules)
        )
    }

    private func makeID(prefix: String) -> String {
        nextID += 1
        return "\(prefix)\(nextID)"
    }

    func addScheduleRule(_ rule: DeviceScheduleRule, deviceID: DeviceID) async throws -> DeviceScheduleRule {
        try throwIfFailing()
        var added = rule
        added.id = makeID(prefix: "S")
        scheduleRules.append(added)
        return added
    }

    func editScheduleRule(_ rule: DeviceScheduleRule, deviceID: DeviceID) async throws {
        try throwIfFailing()
        guard let index = scheduleRules.firstIndex(where: { $0.id == rule.id }) else {
            throw HomeCoreError.deviceUnavailable("unknown rule")
        }
        scheduleRules[index] = rule
    }

    func removeScheduleRules(ids: [String], deviceID: DeviceID) async throws {
        try throwIfFailing()
        scheduleRules.removeAll { ids.contains($0.id ?? "") }
    }

    func removeAllScheduleRules(deviceID: DeviceID) async throws {
        try throwIfFailing()
        scheduleRules.removeAll()
    }

    func setScheduleEnabled(_ enabled: Bool, deviceID: DeviceID) async throws {
        try throwIfFailing()
    }

    func addCountdownTimer(delaySeconds: Int, desiredStates: [String: JSONValue], deviceID: DeviceID) async throws -> DeviceCountdownRule {
        try throwIfFailing()
        let rule = DeviceCountdownRule(
            id: makeID(prefix: "C"),
            isEnabled: true,
            delaySeconds: delaySeconds,
            remainingSeconds: delaySeconds,
            desiredStates: desiredStates
        )
        countdownRules.append(rule)
        return rule
    }

    func editCountdownTimer(_ rule: DeviceCountdownRule, deviceID: DeviceID) async throws {
        try throwIfFailing()
        guard let index = countdownRules.firstIndex(where: { $0.id == rule.id }) else {
            throw HomeCoreError.deviceUnavailable("unknown timer")
        }
        countdownRules[index] = rule
    }

    func removeCountdownTimers(ids: [String], deviceID: DeviceID) async throws {
        try throwIfFailing()
        countdownRules.removeAll { ids.contains($0.id ?? "") }
    }

    func removeAllCountdownTimers(deviceID: DeviceID) async throws {
        try throwIfFailing()
        countdownRules.removeAll()
    }

    func replaceCountdownTimer(delaySeconds: Int, desiredStates: [String: JSONValue], deviceID: DeviceID) async throws -> DeviceCountdownRule {
        try throwIfFailing()
        countdownRules.removeAll()
        return try await addCountdownTimer(delaySeconds: delaySeconds, desiredStates: desiredStates, deviceID: deviceID)
    }

    func addAwayModeRule(_ rule: DeviceAwayModeRule, deviceID: DeviceID) async throws -> DeviceAwayModeRule {
        try throwIfFailing()
        var added = rule
        added.id = makeID(prefix: "A")
        awayModeRules.append(added)
        return added
    }

    func editAwayModeRule(_ rule: DeviceAwayModeRule, deviceID: DeviceID) async throws {
        try throwIfFailing()
        guard let index = awayModeRules.firstIndex(where: { $0.id == rule.id }) else {
            throw HomeCoreError.deviceUnavailable("unknown rule")
        }
        awayModeRules[index] = rule
    }

    func removeAwayModeRules(ids: [String], deviceID: DeviceID) async throws {
        try throwIfFailing()
        awayModeRules.removeAll { ids.contains($0.id ?? "") }
    }

    func removeAllAwayModeRules(deviceID: DeviceID) async throws {
        try throwIfFailing()
        awayModeRules.removeAll()
    }

    func setAwayModeEnabled(_ enabled: Bool, deviceID: DeviceID) async throws {
        try throwIfFailing()
    }
}

@MainActor
@Suite("Device automation model")
struct DeviceAutomationModelTests {

    private let deviceID: DeviceID = "tapo.main:plug-1"

    private func makeModel(
        adapter: FakeAutomationAdapter,
        now: Date = Date(timeIntervalSince1970: 10_000)
    ) -> DeviceAutomationModel {
        DeviceAutomationModel(deviceID: deviceID, resolveAdapter: { _ in adapter }, now: { now })
    }

    private func waitForLoaded(_ model: DeviceAutomationModel) async -> DeviceAutomationSnapshot? {
        for _ in 0..<200 {
            if case .loaded(let snapshot, _) = model.viewState.loadState {
                return snapshot
            }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        return nil
    }

    private func waitForOperationEnd(_ model: DeviceAutomationModel) async {
        for _ in 0..<200 where model.viewState.isPerformingOperation {
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    @Test func loadPublishesSnapshotWithReadInstant() async {
        let adapter = FakeAutomationAdapter(scheduleRules: [
            DeviceScheduleRule(id: "S1", time: .clock(hour: 7, minute: 0), repeatDays: .everyDay, desiredStates: ["on": .bool(true)])
        ])
        let model = makeModel(adapter: adapter)
        model.load()
        let snapshot = await waitForLoaded(model)
        #expect(snapshot?.schedule?.rules.count == 1)
        if case .loaded(_, let at) = model.viewState.loadState {
            #expect(at == Date(timeIntervalSince1970: 10_000))
        } else {
            Issue.record("expected loaded state")
        }
    }

    @Test func loadFailurePublishesConciseCopyWithoutDiagnosticDetail() async {
        let adapter = FakeAutomationAdapter()
        await adapter.failOnCall(0)
        let model = makeModel(adapter: adapter)
        model.load()
        for _ in 0..<200 {
            if case .failed(let copy) = model.viewState.loadState {
                #expect(copy == DeviceAutomationModel.loadErrorCopy)
                #expect(!copy.contains("transport"))
                return
            }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        Issue.record("expected failed load state")
    }

    @Test func savingNewScheduleRuleAddsThenReloadsSnapshot() async {
        let adapter = FakeAutomationAdapter()
        let model = makeModel(adapter: adapter)
        model.load()
        _ = await waitForLoaded(model)

        let rule = DeviceScheduleRule(time: .clock(hour: 19, minute: 0), repeatDays: .everyDay, desiredStates: ["on": .bool(true)])
        model.perform(.saveScheduleRule(rule))
        await waitForOperationEnd(model)

        #expect(model.viewState.operationErrorCopy == nil)
        let rules = model.viewState.snapshot?.schedule?.rules ?? []
        #expect(rules.count == 1)
        #expect(rules.first?.id != nil)
        #expect(rules.first?.time == .clock(hour: 19, minute: 0))
    }

    @Test func togglingRuleEditsTheSnapshotRuleWithFlippedEnable() async {
        let existing = DeviceScheduleRule(id: "S1", isEnabled: true, time: .clock(hour: 7, minute: 0), repeatDays: .weekdays, desiredStates: ["on": .bool(true)])
        let adapter = FakeAutomationAdapter(scheduleRules: [existing])
        let model = makeModel(adapter: adapter)
        model.load()
        _ = await waitForLoaded(model)

        model.perform(.setScheduleRuleEnabled(id: "S1", isEnabled: false))
        await waitForOperationEnd(model)

        let rule = model.viewState.snapshot?.schedule?.rules.first
        #expect(rule?.isEnabled == false)
        // Only the enable flag changes; everything else round-trips untouched.
        #expect(rule?.time == existing.time)
        #expect(rule?.repeatDays == existing.repeatDays)
    }

    @Test func toggleForVanishedRuleFailsHonestly() async {
        let adapter = FakeAutomationAdapter()
        let model = makeModel(adapter: adapter)
        model.load()
        _ = await waitForLoaded(model)

        model.perform(.setScheduleRuleEnabled(id: "missing", isEnabled: false))
        await waitForOperationEnd(model)
        #expect(model.viewState.operationErrorCopy == DeviceAutomationModel.operationErrorCopy)
    }

    @Test func removingScheduleRuleReloadsEmptyList() async {
        let adapter = FakeAutomationAdapter(scheduleRules: [
            DeviceScheduleRule(id: "S1", time: .clock(hour: 7, minute: 0), desiredStates: ["on": .bool(true)])
        ])
        let model = makeModel(adapter: adapter)
        model.load()
        _ = await waitForLoaded(model)

        model.perform(.removeScheduleRule(id: "S1"))
        await waitForOperationEnd(model)
        #expect(model.viewState.snapshot?.schedule?.rules.isEmpty == true)
    }

    @Test func replacingTimerLeavesExactlyOneNewTimer() async {
        let adapter = FakeAutomationAdapter(countdownRules: [
            DeviceCountdownRule(id: "C1", delaySeconds: 600, remainingSeconds: 300, desiredStates: ["on": .bool(false)])
        ])
        let model = makeModel(adapter: adapter)
        model.load()
        _ = await waitForLoaded(model)

        model.perform(.replaceCountdownTimer(delaySeconds: 1800, turnOn: true))
        await waitForOperationEnd(model)

        let rules = model.viewState.snapshot?.countdown?.rules ?? []
        #expect(rules.count == 1)
        #expect(rules.first?.delaySeconds == 1800)
        #expect(rules.first?.desiredStates["on"] == .bool(true))
    }

    @Test func failedWritePublishesOperationErrorButKeepsPriorSnapshot() async {
        let adapter = FakeAutomationAdapter(scheduleRules: [
            DeviceScheduleRule(id: "S1", time: .clock(hour: 7, minute: 0), desiredStates: ["on": .bool(true)])
        ])
        let model = makeModel(adapter: adapter)
        model.load()
        _ = await waitForLoaded(model)

        await adapter.failOnCall(1)
        model.perform(.removeScheduleRule(id: "S1"))
        await waitForOperationEnd(model)

        #expect(model.viewState.operationErrorCopy == DeviceAutomationModel.operationErrorCopy)
        // The pre-write snapshot is still displayed rather than a fabricated
        // empty list, and the rule was never removed adapter-side.
        #expect(model.viewState.snapshot?.schedule?.rules.count == 1)
        #expect(model.viewState.isPerformingOperation == false)
    }

    @Test func writeFollowedByFailedReloadReportsUnconfirmedChange() async {
        let adapter = FakeAutomationAdapter()
        let model = makeModel(adapter: adapter)
        model.load()
        _ = await waitForLoaded(model)

        // Load is call 0, the add write is call 1 and the post-write reload
        // is call 2, so failing call 2 means the write reached the device but
        // HOMEos could not confirm it.
        let rule = DeviceScheduleRule(time: .clock(hour: 19, minute: 0), repeatDays: .everyDay, desiredStates: ["on": .bool(true)])
        await adapter.failOnCall(2)
        model.perform(.saveScheduleRule(rule))
        await waitForOperationEnd(model)

        #expect(model.viewState.operationErrorCopy == DeviceAutomationModel.operationErrorCopy)
    }

    @Test func overlappingWritesAreDropped() async {
        let adapter = FakeAutomationAdapter()
        let model = makeModel(adapter: adapter)
        model.load()
        _ = await waitForLoaded(model)

        let rule = DeviceScheduleRule(time: .clock(hour: 19, minute: 0), repeatDays: .everyDay, desiredStates: ["on": .bool(true)])
        model.perform(.saveScheduleRule(rule))
        // Second intent arrives while the first is in flight.
        model.perform(.saveScheduleRule(rule))
        await waitForOperationEnd(model)

        let count = model.viewState.snapshot?.schedule?.rules.count ?? 0
        #expect(count == 1)
    }
}

private extension FakeAutomationAdapter {
    func failOnCall(_ index: Int) {
        failOnCalls.insert(index)
    }
}
