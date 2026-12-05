import Foundation

public enum StartupPresentation: Equatable, Sendable {

    case searchPanel
    case resumePrompt
    case onboarding

    public static func decide(shouldAutoPresent: Bool, hasResumePrompt: Bool) -> StartupPresentation {
        guard shouldAutoPresent else { return .searchPanel }
        return hasResumePrompt ? .resumePrompt : .onboarding
    }
}
