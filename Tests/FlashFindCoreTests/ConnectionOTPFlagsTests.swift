import XCTest
@testable import FlashFindCore

final class ConnectionOTPFlagsTests: XCTestCase {

    func testConnectedClearsBothFlags() {
        let flags = ConnectionOTPFlags.connected()
        XCTAssertFalse(flags.needsOTP)
        XCTAssertFalse(flags.otpRejected)
    }

    func testFailedWithoutOTPLeavesBothFlagsClear() {
        let flags = ConnectionOTPFlags.failed(otpFailure: nil)
        XCTAssertFalse(flags.needsOTP)
        XCTAssertFalse(flags.otpRejected)
    }

    func testFailedRequiringOTPNeedsOTPButIsNotRejected() {
        let flags = ConnectionOTPFlags.failed(otpFailure: .required)
        XCTAssertTrue(flags.needsOTP)
        XCTAssertFalse(flags.otpRejected)
    }

    func testFailedWithRejectedOTPNeedsOTPAndMarksRejected() {
        let flags = ConnectionOTPFlags.failed(otpFailure: .rejected)
        XCTAssertTrue(flags.needsOTP)
        XCTAssertTrue(flags.otpRejected)
    }
}
