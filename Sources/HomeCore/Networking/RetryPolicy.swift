import Foundation

public struct RetryPolicy: Sendable {
    public var delays: [TimeInterval]

    public init(delays: [TimeInterval]) {
        self.delays = delays
    }

    public static let hiveLogin = RetryPolicy(delays: [0, 5, 10])
    public static let tapoLocal = RetryPolicy(delays: [1, 1, 1])

    public func run<T: Sendable>(_ operation: @Sendable (Int) async throws -> T, shouldRetry: @Sendable (Error) -> Bool) async throws -> T {
        var lastError: Error?
        for (index, delay) in delays.enumerated() {
            if delay > 0 {
                try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
            do {
                return try await operation(index)
            } catch {
                lastError = error
                if !shouldRetry(error) || index == delays.count - 1 {
                    throw error
                }
            }
        }
        throw lastError ?? HomeCoreError.network("Retry operation failed")
    }
}
