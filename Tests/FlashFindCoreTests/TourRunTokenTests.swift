import XCTest
@testable import FlashFindCore

final class TourRunTokenTests: XCTestCase {
    func testStartingANewRunInvalidatesThePreviousToken() {
        var token = TourRunToken()
        let first = token.begin()
        XCTAssertTrue(token.accepts(first))

        let second = token.begin()
        XCTAssertFalse(token.accepts(first), "旧一次的延迟任务到点后必须自己放弃")
        XCTAssertTrue(token.accepts(second))
    }

    func testStopInvalidatesInflightTasks() {
        var token = TourRunToken()
        let run = token.begin()
        token.invalidate()
        XCTAssertFalse(token.accepts(run), "退出后，在飞的启动/收尾任务都不许再动手")
    }

    func testZeroTokenIsNeverAccepted() {
        var token = TourRunToken()
        XCTAssertFalse(token.accepts(0))
        _ = token.begin()
        XCTAssertFalse(token.accepts(0), "0 不是任何一次运行的令牌")
    }
}
