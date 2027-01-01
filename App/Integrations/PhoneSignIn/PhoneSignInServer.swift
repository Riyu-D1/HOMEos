import Darwin
import Foundation
import Network

/// The transport behind phone sign-in, abstracted so shutdown rules can be
/// unit-tested without sockets.
protocol PhoneSignInListening: AnyObject {
    /// Starts listening and returns the bound port.
    func start(handler: @escaping @MainActor (PhoneSignInHTTPRequest, String) async -> Data) async throws -> UInt16
    func stop()
}

/// Temporary LAN-only HTTP listener (Network.framework, iOS 12+). Connections
/// from non-private addresses are dropped; each connection carries one
/// request and is closed after the response.
final class NWPhoneSignInListener: PhoneSignInListening {
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "homeos.phone-signin")
    /// Connections currently being served. Cancelling the listener does not
    /// necessarily tear down in-flight requests, so `stop()` cancels each.
    private var activeConnections: [NWConnection] = []

    func start(handler: @escaping @MainActor (PhoneSignInHTTPRequest, String) async -> Data) async throws -> UInt16 {
        let listener = try NWListener(using: .tcp, on: .any)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in
            self?.accept(connection, handler: handler)
        }
        return try await withCheckedThrowingContinuation { continuation in
            // Handlers run on one serial queue; clearing the handler before
            // resuming guarantees the continuation resumes exactly once.
            listener.stateUpdateHandler = { [weak listener] state in
                switch state {
                case .ready:
                    listener?.stateUpdateHandler = nil
                    continuation.resume(returning: listener?.port?.rawValue ?? 0)
                case .failed(let error):
                    listener?.stateUpdateHandler = nil
                    continuation.resume(throwing: error)
                case .cancelled:
                    listener?.stateUpdateHandler = nil
                    continuation.resume(throwing: CancellationError())
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
    }

    func stop() {
        listener?.newConnectionHandler = nil
        listener?.cancel()
        listener = nil
        let connections = activeConnections
        activeConnections = []
        for connection in connections { connection.cancel() }
    }

    private func accept(_ connection: NWConnection, handler: @escaping @MainActor (PhoneSignInHTTPRequest, String) async -> Data) {
        guard case .hostPort(let host, _) = connection.endpoint, let remote = Self.privateIPv4(host) else {
            connection.cancel()
            return
        }
        activeConnections.append(connection)
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            switch state {
            case .failed, .cancelled:
                guard let self, let connection else { return }
                self.activeConnections.removeAll { $0 === connection }
            default:
                break
            }
        }
        connection.start(queue: queue)
        receive(on: connection, buffer: Data(), remote: remote, handler: handler)
    }

    private func receive(on connection: NWConnection, buffer: Data, remote: String, handler: @escaping @MainActor (PhoneSignInHTTPRequest, String) async -> Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: PhoneSignInHTTPRequest.maximumSize) { [weak self] data, _, isComplete, error in
            var buffer = buffer
            if let data { buffer.append(data) }
            let request: PhoneSignInHTTPRequest?
            do {
                request = try PhoneSignInHTTPRequest.parse(buffer)
            } catch {
                Self.respond(PhoneSignInPage.message(status: 400, title: "Bad request", text: "This request wasn’t understood."), on: connection)
                return
            }
            if let request {
                Task { @MainActor in
                    let response = await handler(request, remote)
                    Self.respond(response, on: connection)
                }
            } else if isComplete || error != nil {
                connection.cancel()
            } else {
                self?.receive(on: connection, buffer: buffer, remote: remote, handler: handler)
            }
        }
    }

    private static func respond(_ data: Data, on connection: NWConnection) {
        connection.send(content: data, completion: .contentProcessed { _ in connection.cancel() })
    }

    /// The listener is bound to `.any` on TCP; callers must present only a
    /// private address. `privateIPv4` is the single source of that policy.
    static func isPrivateIPv4(_ address: String) -> Bool {
        guard let ip = IPv4Address(address) else { return false }
        return privateIPv4(.ipv4(ip)) != nil
    }

    /// Only RFC 1918 and link-local IPv4 peers are served.
    static func privateIPv4(_ host: NWEndpoint.Host) -> String? {
        guard case .ipv4(let address) = host else { return nil }
        let bytes = [UInt8](address.rawValue)
        guard bytes.count == 4 else { return nil }
        let isPrivate = bytes[0] == 10
            || (bytes[0] == 172 && (16...31).contains(bytes[1]))
            || (bytes[0] == 192 && bytes[1] == 168)
            || (bytes[0] == 169 && bytes[1] == 254)
        return isPrivate ? bytes.map(String.init).joined(separator: ".") : nil
    }

    /// The iPad's private IPv4 address, preferring Wi-Fi (`en0`).
    static func localIPv4Address() -> String? {
        var interfaces: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&interfaces) == 0, let first = interfaces else { return nil }
        defer { freeifaddrs(interfaces) }
        var candidates: [(name: String, address: String)] = []
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let entry = pointer.pointee
            guard let socketAddress = entry.ifa_addr, socketAddress.pointee.sa_family == UInt8(AF_INET),
                  (entry.ifa_flags & UInt32(IFF_UP)) != 0, (entry.ifa_flags & UInt32(IFF_LOOPBACK)) == 0 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(socketAddress, socklen_t(socketAddress.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let address = String(cString: host)
            let name = String(cString: entry.ifa_name)
            if let ip = IPv4Address(address), privateIPv4(.ipv4(ip)) != nil, name.hasPrefix("en") {
                candidates.append((name, address))
            }
        }
        return (candidates.first { $0.name == "en0" } ?? candidates.first)?.address
    }
}
