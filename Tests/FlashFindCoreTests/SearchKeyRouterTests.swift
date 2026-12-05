import XCTest
@testable import FlashFindCore

final class SearchKeyRouterTests: XCTestCase {

    private func context(keyCode: UInt16,
                         command: Bool = false,
                         other: Bool = false,
                         inSearchField: Bool = false,
                         inResults: Bool = false,
                         composing: Bool = false,
                         hasToken: Bool = false,
                         keywordEmpty: Bool = true) -> SearchKeyContext {
        SearchKeyContext(keyCode: keyCode, hasCommand: command, hasOtherModifier: other,
                         inSearchField: inSearchField, inResults: inResults, isComposing: composing,
                         hasSearchToken: hasToken, keywordEmpty: keywordEmpty)
    }


    func testSpaceInSearchFieldPassesThrough() {
        XCTAssertEqual(SearchKeyRouter.route(context(keyCode: 49, inSearchField: true)), .passThrough)
    }

    func testSpaceInResultsTriggersQuickLook() {
        XCTAssertEqual(SearchKeyRouter.route(context(keyCode: 49, inResults: true)), .quickLook)
    }

    func testSpaceWithoutScopePassesThrough() {
        XCTAssertEqual(SearchKeyRouter.route(context(keyCode: 49)), .passThrough)
    }

    func testSpaceIsUsableInRealisticQuery() {
        let allPassThrough = "2026 10 10".allSatisfy { character in
            character == " "
                ? SearchKeyRouter.route(context(keyCode: 49, inSearchField: true)) == .passThrough
                : true
        }
        XCTAssertTrue(allPassThrough)
    }


    func testArrowKeysMoveSelectionAcrossSearchScope() {
        XCTAssertEqual(SearchKeyRouter.route(context(keyCode: 125, inSearchField: true)), .move(1))
        XCTAssertEqual(SearchKeyRouter.route(context(keyCode: 126, inSearchField: true)), .move(-1))
        XCTAssertEqual(SearchKeyRouter.route(context(keyCode: 125, inResults: true)), .move(1))
        XCTAssertEqual(SearchKeyRouter.route(context(keyCode: 126, inResults: true)), .move(-1))
        XCTAssertEqual(SearchKeyRouter.route(context(keyCode: 125)), .passThrough)
    }

    func testReturnOpensInBothScopes() {
        for inSearch in [true, false] {
            XCTAssertEqual(SearchKeyRouter.route(context(keyCode: 36, inSearchField: inSearch,
                                                       inResults: !inSearch)), .submit)
        }
    }

    func testEscapeHides() {
        XCTAssertEqual(SearchKeyRouter.route(context(keyCode: 53, inSearchField: true)), .hide)
    }

    func testCommandShortcutsWorkWithoutScope() {
        XCTAssertEqual(SearchKeyRouter.route(context(keyCode: 36, command: true)), .reveal)
        XCTAssertEqual(SearchKeyRouter.route(context(keyCode: 8, command: true)), .copyPath)
    }

    func testUnhandledCommandCombosPassThrough() {
        XCTAssertEqual(SearchKeyRouter.route(context(keyCode: 3, command: true, inSearchField: true)),
                       .passThrough)
    }

    func testModifierCombosPassThrough() {
        XCTAssertEqual(SearchKeyRouter.route(context(keyCode: 36, other: true, inSearchField: true)),
                       .passThrough)
        XCTAssertEqual(SearchKeyRouter.route(context(keyCode: 49, other: true, inSearchField: true)),
                       .passThrough)
    }

    func testComposingNeverIntercepts() {
        XCTAssertEqual(SearchKeyRouter.route(context(keyCode: 36, inSearchField: true, composing: true)),
                       .passThrough)
        XCTAssertEqual(SearchKeyRouter.route(context(keyCode: 49, inSearchField: true, composing: true)),
                       .passThrough)
        XCTAssertEqual(SearchKeyRouter.route(context(keyCode: 36, command: true, composing: true)),
                       .passThrough)
    }

    func testPrintableKeysAreNeverSwallowed() {
        XCTAssertEqual(SearchKeyRouter.route(context(keyCode: 8, inSearchField: true)), .passThrough)
        XCTAssertEqual(SearchKeyRouter.route(context(keyCode: 18, inSearchField: true)), .passThrough)
    }


    func testBackspaceDeletesTokenWhenKeywordIsEmpty() {
        XCTAssertEqual(SearchKeyRouter.route(context(keyCode: 51, inSearchField: true,
                                                     hasToken: true, keywordEmpty: true)),
                       .deleteSearchToken)
    }

    func testBackspaceDoesNotStealWhenKeywordPresent() {
        XCTAssertEqual(SearchKeyRouter.route(context(keyCode: 51, inSearchField: true,
                                                     hasToken: true, keywordEmpty: false)),
                       .passThrough)
    }

    func testBackspacePassesThroughWithoutToken() {
        XCTAssertEqual(SearchKeyRouter.route(context(keyCode: 51, inSearchField: true,
                                                     hasToken: false, keywordEmpty: true)),
                       .passThrough)
    }

}
