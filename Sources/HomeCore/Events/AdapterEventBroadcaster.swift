import Foundation

public final class AdapterEventBroadcaster: @unchecked Sendable {
    private let lock = NSLock()
    private var continuations: [UUID: AsyncStream<AdapterEvent>.Continuation] = [:]

    public init() {}

    public func publish(_ event: AdapterEvent) {
        lock.lock()
        let current = Array(continuations.values)
        lock.unlock()
        for continuation in current {
            continuation.yield(event)
        }
    }

    public func stream() -> AsyncStream<AdapterEvent> {
        let id = UUID()
        return AsyncStream { continuation in
            continuation.onTermination = { [weak self] _ in
                self?.removeContinuation(id)
            }
            lock.lock()
            continuations[id] = continuation
            lock.unlock()
        }
    }

    private func removeContinuation(_ id: UUID) {
        lock.lock()
        continuations.removeValue(forKey: id)
        lock.unlock()
    }
}
