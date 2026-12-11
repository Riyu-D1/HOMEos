import Foundation

public actor HomeEventBus {
    private var continuations: [UUID: AsyncStream<HomeEvent>.Continuation] = [:]
    private var history: [HomeEvent] = []
    private let historyLimit: Int

    public init(historyLimit: Int = 500) {
        self.historyLimit = historyLimit
    }

    public func publish(_ event: HomeEvent) {
        history.append(event)
        if history.count > historyLimit {
            history.removeFirst(history.count - historyLimit)
        }
        for continuation in continuations.values {
            continuation.yield(event)
        }
    }

    public func stream() -> AsyncStream<HomeEvent> {
        let id = UUID()
        return AsyncStream(bufferingPolicy: .bufferingNewest(max(1, historyLimit))) { continuation in
            continuation.onTermination = { [weak self] _ in
                guard let self else { return }
                Task { await self.removeContinuation(id) }
            }
            continuations[id] = continuation
        }
    }

    public func recentEvents(limit: Int = 100) -> [HomeEvent] {
        Array(history.suffix(limit))
    }

    private func removeContinuation(_ id: UUID) {
        continuations.removeValue(forKey: id)
    }
}
