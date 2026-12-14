import Foundation
import HomeAppCore
import HomeCore

/// Deterministic read-only sample snapshot used only for `--sample-ui` UI
/// tests, screenshots and layout validation.
///
/// This is not a fake backend integration and does not execute commands. The
/// production app still creates/starts the real `HomeController` and
/// `HomeStore`, and Diagnostics continues to show that real backend. What is
/// validated here is shell rendering, grouping, navigation and presentation
/// logic against truthful sample values from `SampleHomeData`.
enum ShellSampleData {
    static let generatedAt = SampleHomeData.referenceDate.addingTimeInterval(180)

    private static func uuid(_ value: String) -> UUID {
        guard let uuid = UUID(uuidString: value) else {
            preconditionFailure("Invalid sample event UUID literal")
        }
        return uuid
    }

    static let activity: [HomeEvent] = [
        HomeEvent(
            id: uuid("00000000-0000-0000-0000-000000000001"),
            kind: .commandCompleted,
            integrationID: SampleHomeData.tapoIntegrationID,
            deviceID: SampleHomeData.kitchenLampOn.id,
            occurredAt: SampleHomeData.referenceDate.addingTimeInterval(60),
            summary: "Sample command completed for Kitchen Lamp"
        ),
        HomeEvent(
            id: uuid("00000000-0000-0000-0000-000000000002"),
            kind: .ringMotion,
            integrationID: SampleHomeData.ringIntegrationID,
            deviceID: SampleHomeData.frontDoorbell.id,
            occurredAt: SampleHomeData.referenceDate.addingTimeInterval(-120),
            summary: "Sample Ring motion appeared in delayed history"
        ),
        HomeEvent(
            id: uuid("00000000-0000-0000-0000-000000000003"),
            kind: .adapterHealthChanged,
            integrationID: SampleHomeData.ringIntegrationID,
            occurredAt: SampleHomeData.referenceDate.addingTimeInterval(-150),
            summary: "Sample Ring integration is degraded",
            payload: ["state": .string(AdapterHealthState.degraded.rawValue)]
        )
    ]

    static func snapshot() -> ShellSnapshot {
        var adapterHealth = SampleHomeData.adapterHealth
        if var ringHealth = adapterHealth[SampleHomeData.ringIntegrationID] {
            // The fixture's degradation is specifically delayed Ring history;
            // naming the affected event capabilities keeps sample copy honest
            // instead of pretending all Ring device state is uncertain.
            ringHealth.affectedCapabilities = [.motionEvents, .dingEvents]
            adapterHealth[SampleHomeData.ringIntegrationID] = ringHealth
        }
        return ShellSnapshot(
            homes: [SampleHomeData.home],
            rooms: SampleHomeData.rooms,
            devices: SampleHomeData.devices,
            integrations: SampleHomeData.integrations,
            adapterHealth: adapterHealth,
            loadingState: LoadingState(),
            favouriteDeviceIDs: [SampleHomeData.kitchenLampOn.id],
            pendingCommands: [:],
            commandErrors: [:],
            recentActivity: activity,
            mode: .sampleReadOnly,
            generatedAt: generatedAt
        )
    }

    static let presentation = ShellPresentationFactory.makePresentation(snapshot: snapshot())
}
