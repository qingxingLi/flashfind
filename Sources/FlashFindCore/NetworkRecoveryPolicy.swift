import Foundation

public enum NetworkRecoveryPolicy {
    public static let replayDebounce: TimeInterval = 2

    public static func shouldReplay(wasSatisfied: Bool, isSatisfied: Bool,
                                    secondsSinceLastReplay: TimeInterval?) -> Bool {
        guard isSatisfied, !wasSatisfied else { return false }
        if let gap = secondsSinceLastReplay, gap < replayDebounce { return false }
        return true
    }

    public static func shouldReplaySource(isEnabled: Bool,
                                          isConnectConfigured: Bool,
                                          rememberPassword: Bool,
                                          providerReady: Bool,
                                          connectTaskRunning: Bool,
                                          needsLogin: Bool) -> Bool {
        guard isEnabled, isConnectConfigured, rememberPassword, needsLogin else { return false }
        return !providerReady && !connectTaskRunning
    }
}
