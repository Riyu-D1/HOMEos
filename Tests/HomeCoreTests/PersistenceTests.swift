import Foundation
import GRDB
import Testing
@testable import HomeCore

struct PersistenceTests {
    @Test func deviceRoundTrip() async throws {
        let persistence = try PersistenceController()
        let device = Device(
            id: DeviceID(integrationID: "tapo", nativeID: "abc"),
            integrationID: "tapo",
            nativeID: "abc",
            name: "Lamp",
            manufacturer: "TP-Link",
            model: "L530E",
            capabilities: [
                .power(PowerCapability()),
                .brightness(BrightnessCapability()),
                .colorHSV(ColorHSVCapability())
            ],
            state: DeviceState(values: [
                .power: .bool(true),
                .brightnessPercent: .int(55),
                .hueDegrees: .int(120)
            ], isReachable: true),
            connectivity: .online,
            metadata: ["host": "192.0.2.10"]
        )

        try await persistence.saveDevice(device)
        let loaded = try await persistence.device(id: device.id)
        #expect(loaded == device)
    }

    @Test func eventRoundTripAndPrune() async throws {
        let persistence = try PersistenceController()
        let now = Date()
        let first = HomeEvent(kind: .diagnostic, occurredAt: now.addingTimeInterval(-1), summary: "first")
        let second = HomeEvent(kind: .diagnostic, occurredAt: now, summary: "second")
        try await persistence.appendEvent(first)
        try await persistence.appendEvent(second)
        var events = try await persistence.recentEvents(limit: 10)
        #expect(events.map(\.summary) == ["second", "first"])
        try await persistence.pruneEvents(keeping: 1)
        events = try await persistence.recentEvents(limit: 10)
        #expect(events.map(\.summary) == ["second"])
    }

    @Test func negativePruneCountsDoNotEraseHistory() async throws {
        let persistence = try PersistenceController()
        let deviceID = DeviceID(integrationID: "mock", nativeID: "plug")
        try await persistence.appendEvent(HomeEvent(kind: .diagnostic, summary: "kept"))
        try await persistence.saveCommandResult(CommandResult(deviceID: deviceID, command: .setPower(true), status: .completed))

        try await persistence.pruneEvents(keeping: -1)
        try await persistence.pruneCommandResults(keeping: -1)

        #expect(try await persistence.eventCount() == 1)
        #expect(try await persistence.commandResultCount() == 1)
    }

    @Test func automaticRetentionPrunesEventsAndCommandResultsByCountAndAge() async throws {
        let persistence = try PersistenceController(
            eventRetentionCount: 2,
            eventRetentionAge: 60,
            commandRetentionCount: 2,
            commandRetentionAge: 60
        )
        let now = Date()
        try await persistence.appendEvent(HomeEvent(kind: .diagnostic, occurredAt: now.addingTimeInterval(-120), summary: "expired"))
        try await persistence.appendEvent(HomeEvent(kind: .diagnostic, occurredAt: now.addingTimeInterval(-2), summary: "older"))
        try await persistence.appendEvent(HomeEvent(kind: .diagnostic, occurredAt: now.addingTimeInterval(-1), summary: "newer"))
        try await persistence.appendEvent(HomeEvent(kind: .diagnostic, occurredAt: now, summary: "newest"))

        let events = try await persistence.recentEvents(limit: 10)
        #expect(events.map(\.summary) == ["newest", "newer"])
        #expect(try await persistence.eventCount() == 2)

        let deviceID = DeviceID(integrationID: "mock", nativeID: "plug")
        try await persistence.saveCommandResult(CommandResult(deviceID: deviceID, command: .setPower(true), status: .completed, completedAt: now.addingTimeInterval(-120)))
        try await persistence.saveCommandResult(CommandResult(deviceID: deviceID, command: .setPower(false), status: .completed, completedAt: now.addingTimeInterval(-2)))
        try await persistence.saveCommandResult(CommandResult(deviceID: deviceID, command: .setPower(true), status: .completed, completedAt: now.addingTimeInterval(-1)))
        try await persistence.saveCommandResult(CommandResult(deviceID: deviceID, command: .setPower(false), status: .completed, completedAt: now))
        #expect(try await persistence.commandResultCount() == 2)
    }

    @Test func fileBackedDatabaseUsesWALJournalMode() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("homeos-persistence-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("homeos.sqlite").path
        let persistence = try PersistenceController(path: path)
        try await persistence.saveHome(Home(name: "Home"))

        let verificationQueue = try DatabaseQueue(path: path)
        let journalMode = try await verificationQueue.read { db in
            try String.fetchOne(db, sql: "PRAGMA journal_mode")
        }

        #expect(journalMode?.lowercased() == "wal")
    }

    @Test func settingsRoundTrip() async throws {
        let persistence = try PersistenceController()
        try await persistence.setSetting("value", forKey: "plain-setting")
        let value = try await persistence.setting(forKey: "plain-setting")
        #expect(value == "value")
    }
}
