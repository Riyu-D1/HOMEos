import Foundation

public final class AdapterEventBroadcaster: @unchecked Sendable {
    private static let streamBufferLimit = 100

    private let lock = NSLock()
    private var continuations: [UUID: AsyncStream<AdapterEvent>.Continuation] = [:]
    private var deviceSnapshot: [DeviceID: Device] = [:]
    private var hasDeviceSnapshot = false

    public init() {}

    public func publish(_ event: AdapterEvent) {
        lock.lock()
        switch event {
        case .devicesChanged(let devices):
            hasDeviceSnapshot = true
            deviceSnapshot.removeAll()
            for device in devices {
                deviceSnapshot[device.id] = device
            }
        case .deviceStateChanged(let device):
            if hasDeviceSnapshot {
                deviceSnapshot[device.id] = device
            }
        case .homeEvent, .tapoDiscoveryHosts:
            break
        }
        let current = Array(continuations.values)
        lock.unlock()
        for continuation in current {
            continuation.yield(event)
        }
    }

    public func stream() -> AsyncStream<AdapterEvent> {
        let id = UUID()
        return AsyncStream(bufferingPolicy: .bufferingNewest(Self.streamBufferLimit)) { continuation in
            continuation.onTermination = { [weak self] _ in
                self?.removeContinuation(id)
            }
            lock.lock()
            continuations[id] = continuation
            if hasDeviceSnapshot {
                let replayDevices = deviceSnapshot.values.sorted(by: { $0.id.rawValue < $1.id.rawValue })
                continuation.yield(.devicesChanged(replayDevices))
            }
            lock.unlock()
        }
    }

    private func removeContinuation(_ id: UUID) {
        lock.lock()
        continuations.removeValue(forKey: id)
        lock.unlock()
    }
}
