import XCTest
@testable import FlashFindCore

final class ResearchButtonDecisionTests: XCTestCase {

    func testEmptyKeywordDisablesResearch() {
        XCTAssertTrue(ResearchButtonDecision.isDisabled(keyword: ""))
    }

    func testWhitespaceOnlyKeywordDisablesResearch() {
        XCTAssertTrue(ResearchButtonDecision.isDisabled(keyword: "   "))
        XCTAssertTrue(ResearchButtonDecision.isDisabled(keyword: "\n\t "))
    }

    func testKeywordWithSurroundingSpacesEnablesResearch() {
        XCTAssertFalse(ResearchButtonDecision.isDisabled(keyword: "报告"))
        XCTAssertFalse(ResearchButtonDecision.isDisabled(keyword: " 报告 "))
    }
}
