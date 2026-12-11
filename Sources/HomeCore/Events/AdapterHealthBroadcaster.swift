import Foundation

public final class AdapterHealthBroadcaster: @unchecked Sendable {
    private let lock = NSLock()
    private var continuations: [UUID: AsyncStream<AdapterHealth>.Continuation] = [:]
    private var current: AdapterHealth

    public init(initial: AdapterHealth = .notConfigured) {
        self.current = initial
    }

    public func publish(_ health: AdapterHealth) {
        lock.lock()
        current = health
        let currentContinuations = Array(continuations.values)
        lock.unlock()
        for continuation in currentContinuations {
            continuation.yield(health)
        }
    }

    public func health() -> AdapterHealth {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    public func stream(replayCurrent: Bool = true) -> AsyncStream<AdapterHealth> {
        let id = UUID()
        return AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            continuation.onTermination = { [weak self] _ in
                self?.removeContinuation(id)
            }
            lock.lock()
            continuations[id] = continuation
            let existing = current
            lock.unlock()
            if replayCurrent {
                continuation.yield(existing)
            }
        }
    }

    private func removeContinuation(_ id: UUID) {
        lock.lock()
        continuations.removeValue(forKey: id)
        lock.unlock()
    }
}
