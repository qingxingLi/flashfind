import XCTest
@testable import FlashFindCore

final class AppVersionTests: XCTestCase {

    func testShowsShortVersionAlone() {
        XCTAssertEqual(AppVersion.displayText(short: "1.0.1"), "1.0.1")
    }

    func testTrimsSurroundingWhitespace() {
        XCTAssertEqual(AppVersion.displayText(short: " 1.0.1 "), "1.0.1")
        XCTAssertEqual(AppVersion.displayText(short: "\n1.0.1\t"), "1.0.1")
    }

    func testShowsPlaceholderWhenNothingIsKnown() {
        XCTAssertEqual(AppVersion.displayText(short: nil), "—")
        XCTAssertEqual(AppVersion.displayText(short: ""), "—")
        XCTAssertEqual(AppVersion.displayText(short: "   "), "—")
    }
}
