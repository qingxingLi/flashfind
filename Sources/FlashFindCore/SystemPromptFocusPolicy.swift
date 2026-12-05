import Foundation

public enum SystemPromptFocusPolicy {

    public static let dismissalGrace: TimeInterval = 1.2

    public static let startupUnlockDelay: TimeInterval = 0.8

    public enum VisibilityBeforePrompt: Sendable, Equatable {
        case visible
        case hidden
        case unknown
    }

    public enum Recovery: String, Sendable, Equatable {
        case none
        case activateOnly
        case showAndActivate
    }

    public static func blocksDismissal(promptInFlight: Bool,
                                       secondsSincePromptEnded: TimeInterval?,
                                       grace: TimeInterval = dismissalGrace) -> Bool {
        if promptInFlight { return true }
        guard let gap = secondsSincePromptEnded else { return false }
        return gap >= 0 && gap < grace
    }

    public static func recovery(visibilityBeforePrompt: VisibilityBeforePrompt,
                                isVisibleAfterPrompt: Bool,
                                hasPreferencesWindow: Bool,
                                onboardingVisible: Bool) -> Recovery {
        guard !hasPreferencesWindow, !onboardingVisible else { return .none }
        guard visibilityBeforePrompt != .hidden else { return .none }
        return isVisibleAfterPrompt ? .activateOnly : .showAndActivate
    }
}
