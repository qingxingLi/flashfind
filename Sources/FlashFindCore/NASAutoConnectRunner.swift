import Foundation

public struct NASAutoConnectPolicy: Sendable {
    public static let maxAttempts = 5
    public static let backoff: [TimeInterval] = [5, 15, 40, 60]

    public static func delay(afterFailure attempt: Int) -> TimeInterval? {
        guard attempt >= 0, attempt < backoff.count else { return nil }
        return backoff[attempt]
    }

    public static func shouldRetry(_ error: Error) -> Bool {
        if ConnectionFailureText.isOTPRequired(error) { return false }
        if case .authorizationRequired = error as? FlashFindError { return false }
        return true
    }
}

public enum NASAutoConnectOutcome: Sendable {
    case connected
    case failed(attemptsMade: Int, lastError: Error)
    case settled
}

@MainActor
public final class NASAutoConnectRunner {
    public var attempt: () async throws -> Bool = { true }
    public var stillValid: () -> Bool = { true }
    /// 默认执行真实退避；单测显式注入 mock 时不受影响。
    public var sleep: (TimeInterval) async -> Void = { seconds in
        guard seconds > 0 else { return }
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }
    public var log: (String) -> Void = { _ in }

    public init() {}

    public func run() async -> NASAutoConnectOutcome {
        var attemptsMade = 0
        var lastError: Error?
        for index in 0..<NASAutoConnectPolicy.maxAttempts {
            guard stillValid(), !Task.isCancelled else { return .settled }
            attemptsMade += 1
            do {
                if try await attempt() { return .connected }
                return .settled
            } catch {
                lastError = error
                guard stillValid() else { return .settled }
                guard NASAutoConnectPolicy.shouldRetry(error),
                      let delay = NASAutoConnectPolicy.delay(afterFailure: index) else {
                    return .failed(attemptsMade: attemptsMade, lastError: error)
                }
                log("自动连接第 \(attemptsMade) 次失败，\(Int(delay)) 秒后重试")
                await sleep(delay)
            }
        }
        if let lastError { return .failed(attemptsMade: attemptsMade, lastError: lastError) }
        return .settled
    }
}
