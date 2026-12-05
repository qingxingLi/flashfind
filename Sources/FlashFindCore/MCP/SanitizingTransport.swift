import Foundation
import Logging
import MCP

public actor SanitizingTransport: Transport {

    private let wrapped: any Transport

    public nonisolated let logger: Logger

    public init(wrapping wrapped: any Transport,
                logger: Logger = Logger(label: "flashfind.mcp.transport")) {
        self.wrapped = wrapped
        self.logger = logger
    }

    public func connect() async throws {
        try await wrapped.connect()
    }

    public func disconnect() async {
        await wrapped.disconnect()
    }

    public func send(_ data: Data) async throws {
        try await wrapped.send(data)
    }

    public func receive() -> AsyncThrowingStream<Data, Swift.Error> {
        AsyncThrowingStream { continuation in
            let task = Task { [wrapped] in
                do {
                    for try await chunk in await wrapped.receive() {
                        continuation.yield(ClientCapabilitySanitizer.sanitize(chunk))
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
