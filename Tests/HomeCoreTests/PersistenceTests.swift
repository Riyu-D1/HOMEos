import Foundation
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
        let first = HomeEvent(kind: .diagnostic, occurredAt: Date(timeIntervalSince1970: 1), summary: "first")
        let second = HomeEvent(kind: .diagnostic, occurredAt: Date(timeIntervalSince1970: 2), summary: "second")
        try await persistence.appendEvent(first)
        try await persistence.appendEvent(second)
        var events = try await persistence.recentEvents(limit: 10)
        #expect(events.map(\.summary) == ["second", "first"])
        try await persistence.pruneEvents(keeping: 1)
        events = try await persistence.recentEvents(limit: 10)
        #expect(events.map(\.summary) == ["second"])
    }

    @Test func settingsRoundTrip() async throws {
        let persistence = try PersistenceController()
        try await persistence.setSetting("value", forKey: "plain-setting")
        let value = try await persistence.setting(forKey: "plain-setting")
        #expect(value == "value")
    }
}
