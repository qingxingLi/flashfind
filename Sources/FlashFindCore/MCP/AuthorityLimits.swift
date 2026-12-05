import Foundation

public struct AuthorityLimits: Equatable, Sendable {

    public var maxRequestBytes: Int

    public var maxResponseBytes: Int

    public var readIdleTimeout: TimeInterval

    public var requestTimeout: TimeInterval

    public var probeTimeout: TimeInterval

    public init(maxRequestBytes: Int = 64 * 1024,
                maxResponseBytes: Int = 4 * 1024 * 1024,
                readIdleTimeout: TimeInterval = 5,
                requestTimeout: TimeInterval = 10,
                probeTimeout: TimeInterval = 0.5) {
        self.maxRequestBytes = maxRequestBytes
        self.maxResponseBytes = maxResponseBytes
        self.readIdleTimeout = readIdleTimeout
        self.requestTimeout = requestTimeout
        self.probeTimeout = probeTimeout
    }
}
