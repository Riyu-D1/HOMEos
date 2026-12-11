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
}
