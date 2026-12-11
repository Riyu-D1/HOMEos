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

    @Test func slowHomeEventSubscriberKeepsOnlyNewestBoundedEvents() async {
        let bus = HomeEventBus(historyLimit: 20)
        let stream = await bus.stream()
        for index in 1...25 {
            await bus.publish(HomeEvent(kind: .diagnostic, summary: "event-\(index)"))
        }

        var iterator = stream.makeAsyncIterator()
        var summaries: [String] = []
        for _ in 0..<20 {
            if let event = await iterator.next() {
                summaries.append(event.summary)
            }
        }
        #expect(summaries == (6...25).map { "event-\($0)" })
    }

    @Test func slowAdapterEventSubscriberKeepsOnlyNewestBoundedEvents() async {
        let broadcaster = AdapterEventBroadcaster()
        let stream = broadcaster.stream()
        for index in 1...105 {
            broadcaster.publish(.homeEvent(HomeEvent(kind: .diagnostic, summary: "event-\(index)")))
        }

        var iterator = stream.makeAsyncIterator()
        let first = await iterator.next()
        guard case .homeEvent(let event)? = first else {
            Issue.record("Expected buffered home event")
            return
        }
        #expect(event.summary == "event-6")
    }

    @Test func slowAdapterHealthSubscriberKeepsOnlyLatestHealth() async {
        let broadcaster = AdapterHealthBroadcaster()
        let stream = broadcaster.stream()
        broadcaster.publish(AdapterHealth(state: .authenticating))
        broadcaster.publish(AdapterHealth(state: .offline))
        broadcaster.publish(AdapterHealth(state: .degraded))
        broadcaster.publish(AdapterHealth(state: .ready))

        var iterator = stream.makeAsyncIterator()
        let first = await iterator.next()
        #expect(first?.state == .ready)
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
