import XCTest
@testable import FlashFindCore

final class SearchResultNavigationTests: XCTestCase {
    private func space(_ navigation: SearchResultNavigation, composing: Bool = false) -> SearchKeyRoute {
        SearchKeyRouter.route(SearchKeyContext(keyCode: 49, hasCommand: false, hasOtherModifier: false,
            inSearchField: !navigation.isActive, inResults: navigation.isActive, isComposing: composing))
    }

    func testTypingSpacesThenNavigatingResultsPreviewsWithoutChangingQuery() {
        var navigation = SearchResultNavigation()
        XCTAssertEqual(space(navigation), .passThrough)
        navigation.record(.move(1), hasResult: true)
        XCTAssertEqual(space(navigation), .quickLook)
        navigation.record(.quickLook, hasResult: true)
        XCTAssertEqual(space(navigation), .quickLook)
        navigation.record(.passThrough, hasResult: true)
        XCTAssertEqual(space(navigation), .passThrough)
    }

    func testNoResultAndQueryChangeDoNotSwallowSpace() {
        var navigation = SearchResultNavigation()
        navigation.record(.move(1), hasResult: false)
        XCTAssertEqual(space(navigation), .passThrough)
        navigation.record(.move(1), hasResult: true)
        navigation.reset()
        XCTAssertEqual(space(navigation), .passThrough)
    }

    func testCompositionStillOwnsSpaceAndOtherRoutesResetNavigation() {
        var navigation = SearchResultNavigation()
        navigation.record(.move(1), hasResult: true)
        XCTAssertEqual(space(navigation, composing: true), .passThrough)
        navigation.record(.hide, hasResult: true)
        XCTAssertFalse(navigation.isActive)
    }
}
