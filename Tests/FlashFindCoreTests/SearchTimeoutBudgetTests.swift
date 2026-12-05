import XCTest
@testable import FlashFindCore

final class SearchTimeoutBudgetTests: XCTestCase {

    func testZeroSecondsClampsToOneSecond() {
        XCTAssertEqual(SearchTimeoutBudget.queryBudgetMs(seconds: 0), 1000)
    }

    func testOneSecondIsOneThousandMilliseconds() {
        XCTAssertEqual(SearchTimeoutBudget.queryBudgetMs(seconds: 1), 1000)
    }

    func testSixtySecondsIsSixtyThousandMilliseconds() {
        XCTAssertEqual(SearchTimeoutBudget.queryBudgetMs(seconds: 60), 60000)
    }

    func testOneHundredTwentySecondsIsOneHundredTwentyThousandMilliseconds() {
        XCTAssertEqual(SearchTimeoutBudget.queryBudgetMs(seconds: 120), 120000)
    }

    func testAboveTheCapClampsToOneHundredTwentySeconds() {
        XCTAssertEqual(SearchTimeoutBudget.queryBudgetMs(seconds: 200), 120000)
    }
}
