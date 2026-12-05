import XCTest
@testable import FlashFindCore

final class StartupPresentationTests: XCTestCase {

    func testCompletedRunGoesStraightToSearchPanel() {
        XCTAssertEqual(StartupPresentation.decide(shouldAutoPresent: false, hasResumePrompt: false),
                       .searchPanel)
        XCTAssertEqual(StartupPresentation.decide(shouldAutoPresent: false, hasResumePrompt: true),
                       .searchPanel, "走完了再问也没有意义，guard 必须短路")
    }

    func testFreshInstallPresentsOnboardingDirectly() {
        XCTAssertEqual(StartupPresentation.decide(shouldAutoPresent: true, hasResumePrompt: false),
                       .onboarding)
    }

    func testMidFlowExitAsksToResume() {
        XCTAssertEqual(StartupPresentation.decide(shouldAutoPresent: true, hasResumePrompt: true),
                       .resumePrompt)
    }
}
