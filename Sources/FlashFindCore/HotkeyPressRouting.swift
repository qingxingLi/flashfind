import Foundation

public enum HotkeyPressRouting: Equatable, Sendable {

    case finishRecording
    case suppressDuringOnboarding
    case toggleSearchPanel

    public static func decide(isRecordingShortcut: Bool, onboardingVisible: Bool) -> HotkeyPressRouting {
        if isRecordingShortcut { return .finishRecording }
        return onboardingVisible ? .suppressDuringOnboarding : .toggleSearchPanel
    }
}
