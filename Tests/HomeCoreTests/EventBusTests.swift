import Foundation
import Testing
@testable import HomeCore

struct EventBusTests {
    @Test func multipleSubscribersReceivePublishedEvent() async {
        let bus = HomeEventBus()
        let first = await bus.stream()
        let second = await bus.stream()
        let event = HomeEvent(kind: .diagnostic, summary: "hello")
        await bus.publish(event)

        var firstIterator = first.makeAsyncIterator()
        var secondIterator = second.makeAsyncIterator()
        let receivedFirst = await firstIterator.next()
        let receivedSecond = await secondIterator.next()
        #expect(receivedFirst?.id == event.id)
        #expect(receivedSecond?.id == event.id)
    }

    @Test func adapterEventBroadcasterReplaysLatestDeviceSnapshotToLateSubscriber() async {
        let broadcaster = AdapterEventBroadcaster()
        let deviceID = DeviceID(integrationID: "test", nativeID: "device")
        var device = Device(id: deviceID, integrationID: "test", nativeID: "device", name: "Device", capabilities: [.power(PowerCapability())])
        broadcaster.publish(.devicesChanged([device]))
        device.state[.power] = .bool(true)
        broadcaster.publish(.deviceStateChanged(device))

        let stream = broadcaster.stream()
        var iterator = stream.makeAsyncIterator()
        let event = await iterator.next()
        guard case .devicesChanged(let devices)? = event else {
            Issue.record("Expected replayed device snapshot")
            return
        }
        #expect(devices.count == 1)
        #expect(devices[0].state[.power]?.boolValue == true)
    }
}
