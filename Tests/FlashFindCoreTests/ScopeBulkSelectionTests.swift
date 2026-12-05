import XCTest
@testable import FlashFindCore

final class ScopeBulkSelectionTests: XCTestCase {

    func testNormalizedDeduplicatesAndSorts() {
        XCTAssertEqual(ScopeBulkSelection.normalized(["/B", "/A", "/B"]), ["/A", "/B"])
        XCTAssertEqual(ScopeBulkSelection.normalized([]), [])
    }

    func testBulkActionsAreOfferedOnlyWithMoreThanOneShare() {
        XCTAssertFalse(ScopeBulkSelection.isOffered(available: []),
                       "一个位置都没有时不该给全选")
        XCTAssertFalse(ScopeBulkSelection.isOffered(available: ["/A"]),
                       "只有一个位置时，全选和「勾上那一个」是同一件事")
        XCTAssertTrue(ScopeBulkSelection.isOffered(available: ["/A", "/B"]))
        XCTAssertFalse(ScopeBulkSelection.isOffered(available: ["/A", "/A"]),
                       "同一个位置写两遍还是一个位置")
    }

    func testAllSelectedRequiresEveryAvailableShare() {
        XCTAssertTrue(ScopeBulkSelection.isAllSelected(available: ["/A", "/B"], selected: ["/A", "/B"]))
        XCTAssertFalse(ScopeBulkSelection.isAllSelected(available: ["/A", "/B"], selected: ["/A"]),
                       "少一个就不是全选")
        XCTAssertTrue(ScopeBulkSelection.isAllSelected(available: ["/A"], selected: ["/A", "/旧"]))
        XCTAssertFalse(ScopeBulkSelection.isAllSelected(available: [], selected: []))
    }

    func testSelectAllIsEnabledOnlyWhileSomethingIsMissing() {
        XCTAssertTrue(ScopeBulkSelection.canSelectAll(available: ["/A", "/B"], selected: []))
        XCTAssertTrue(ScopeBulkSelection.canSelectAll(available: ["/A", "/B"], selected: ["/A"]))
        XCTAssertFalse(ScopeBulkSelection.canSelectAll(available: ["/A", "/B"], selected: ["/A", "/B"]),
                       "已经全勾完了，「全选」该灰掉")
        XCTAssertFalse(ScopeBulkSelection.canSelectAll(available: [], selected: []))
    }

    func testSelectAllDropsSharesThatAreNoLongerAvailable() {
        XCTAssertEqual(ScopeBulkSelection.selectAll(available: ["/B", "/A"]), ["/A", "/B"])
    }

    func testClearAllIsEnabledOnlyWhenSomethingVisibleIsSelected() {
        XCTAssertTrue(ScopeBulkSelection.canClearAll(available: ["/A", "/B"], selected: ["/A"]))
        XCTAssertFalse(ScopeBulkSelection.canClearAll(available: ["/A", "/B"], selected: []))
        XCTAssertFalse(ScopeBulkSelection.canClearAll(available: ["/A", "/B"], selected: ["/旧"]),
                       "看不见的勾不该让「取消全选」亮起来")
        XCTAssertFalse(ScopeBulkSelection.canClearAll(available: [], selected: ["/旧"]))
    }

    func testClearAllReturnsEmptySelection() {
        XCTAssertEqual(ScopeBulkSelection.clearAll(), [],
                       "取消全选就是一个都不勾，包括界面看不见的旧位置")
    }
}
