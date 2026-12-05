import XCTest
@testable import FlashFindCore

final class WindowDragIntentTests: XCTestCase {

    func testPointerDownWithoutAutoPlacementIsAUserDrag() {
        XCTAssertTrue(WindowDragIntent.isUserDrag(pointerDown: true, autoPlaced: false))
    }

    func testAutoPlacementIsNeverAUserDrag() {
        XCTAssertFalse(WindowDragIntent.isUserDrag(pointerDown: true, autoPlaced: true))
    }

    func testMoveWithoutTheMouseButtonIsNotAUserDrag() {
        XCTAssertFalse(WindowDragIntent.isUserDrag(pointerDown: false, autoPlaced: false))
    }

    func testNeitherConditionIsNotAUserDrag() {
        XCTAssertFalse(WindowDragIntent.isUserDrag(pointerDown: false, autoPlaced: true))
    }
}
