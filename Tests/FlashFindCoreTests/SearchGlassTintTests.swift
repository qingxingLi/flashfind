import XCTest
@testable import FlashFindCore

final class SearchGlassTintTests: XCTestCase {

    func testLightFilmIsThinButPresent() {
        XCTAssertGreaterThan(SearchGlassTint.alpha(dark: false), 0)
        XCTAssertLessThan(SearchGlassTint.alpha(dark: false), 0.3)
    }

    func testDarkFilmIsVisibleButNotSolid() {
        XCTAssertGreaterThan(SearchGlassTint.alpha(dark: true), 0.1)
        XCTAssertLessThan(SearchGlassTint.alpha(dark: true), 0.7)
    }
}
