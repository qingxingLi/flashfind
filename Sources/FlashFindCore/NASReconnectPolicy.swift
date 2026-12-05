import Foundation

public struct NASReconnectPolicy: Sendable {

    public let cooldown: TimeInterval

    public init(cooldown: TimeInterval = 10) {
        self.cooldown = cooldown
    }

    public func mayAttempt(sessionClosed: Bool, hasReconnectHook: Bool,
                           lastAttemptAt: Date?, now: Date = Date()) -> Bool {
        guard !sessionClosed, hasReconnectHook else { return false }
        guard let lastAttemptAt else { return true }
        return now.timeIntervalSince(lastAttemptAt) >= cooldown
    }
}
