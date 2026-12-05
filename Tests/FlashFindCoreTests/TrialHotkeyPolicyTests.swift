import XCTest
@testable import FlashFindCore

final class TrialHotkeyPolicyTests: XCTestCase {
    func testYieldsWhenTrialIsAlreadyRunningAtLaunch() {
        XCTAssertTrue(TrialHotkeyPolicy.shouldYield(trialRunning: true),
                      "★ 试用包先于正式版启动（常驻 / 登录项顺序）也必须让键")
    }

    func testRegistersWhenNoTrialIsRunning() {
        XCTAssertFalse(TrialHotkeyPolicy.shouldYield(trialRunning: false))
    }

    func testYieldFollowsTrialPresenceChanges() {
        var trialRunning = false
        XCTAssertFalse(TrialHotkeyPolicy.shouldYield(trialRunning: trialRunning))

        trialRunning = true
        XCTAssertTrue(TrialHotkeyPolicy.shouldYield(trialRunning: trialRunning))

        trialRunning = false
        XCTAssertFalse(TrialHotkeyPolicy.shouldYield(trialRunning: trialRunning))
    }
}
