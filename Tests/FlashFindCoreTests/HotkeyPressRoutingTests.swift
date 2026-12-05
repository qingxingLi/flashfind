import XCTest
@testable import FlashFindCore

final class HotkeyPressRoutingTests: XCTestCase {

    func testRecordingPressFinishesRecordingEvenDuringOnboarding() {
        XCTAssertEqual(HotkeyPressRouting.decide(isRecordingShortcut: true, onboardingVisible: true),
                       .finishRecording)
        XCTAssertEqual(HotkeyPressRouting.decide(isRecordingShortcut: true, onboardingVisible: false),
                       .finishRecording)
    }

    func testOnboardingVisiblePressIsSuppressed() {
        XCTAssertEqual(HotkeyPressRouting.decide(isRecordingShortcut: false, onboardingVisible: true),
                       .suppressDuringOnboarding)
    }

    func testOrdinaryPressTogglesSearchPanel() {
        XCTAssertEqual(HotkeyPressRouting.decide(isRecordingShortcut: false, onboardingVisible: false),
                       .toggleSearchPanel)
    }
}
