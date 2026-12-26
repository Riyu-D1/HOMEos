import Foundation

/// iOS 15 `URLSessionWebSocketTask` implementation of Ring's signalling socket.
/// The task is resumed on creation and cancelled on `close`.
public final class URLSessionRingSignallingSocket: RingSignallingSocket, @unchecked Sendable {
    private let task: URLSessionWebSocketTask

    public init(request: URLRequest, session: URLSession = .shared) {
        task = session.webSocketTask(with: request)
        task.resume()
    }

    public func send(_ text: String) async throws {
        try await task.send(.string(text))
    }

    public func receive() async throws -> String {
        switch try await task.receive() {
        case .string(let text):
            return text
        case .data(let data):
            return String(decoding: data, as: UTF8.self)
        @unknown default:
            throw URLError(.cannotDecodeContentData)
        }
    }

    public func close() async {
        task.cancel(with: .normalClosure, reason: nil)
    }
}
