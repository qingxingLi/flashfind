import XCTest
@testable import FlashFindCore

private let tourLayout = TourLayout(
    typeBarHeight: 34,
    sidebarWidth: 132,
    sidebarRowHeight: 32,
    sidebarRowSpacing: 2,
    sidebarPadding: 8,
    rowHeight: 56,
    listPadding: 6,
    pinSize: 28,
    pinInset: 12,
    highlightPadding: 8,
    typeSegmentCount: 10,
    musicSegmentIndex: 7,
    typeBarInset: 14,
    typeSegmentSpacing: 4,
    musicLocationRow: 1,
    fieldInsetForPinTrailing: 12
)

final class TourTargetRectTests: XCTestCase {
    private let results = CGRect(x: 100, y: 200, width: 600, height: 400)
    private let field = CGRect(x: 100, y: 620, width: 600, height: 52)
    private let pinned = CGRect(x: 800, y: 200, width: 600, height: 300)

    func testSearchFieldIsTheWholeWindow() {
        XCTAssertEqual(TourTargetRect.rect(for: .searchField, field: field, results: results, pinned: pinned, layout: tourLayout), field)
    }

    func testTypeBarIsTheTopStripOfResults() {
        let rect = TourTargetRect.rect(for: .typeBar, field: field, results: results, pinned: pinned, layout: tourLayout)
        XCTAssertEqual(rect?.minY, results.maxY - 34)
        XCTAssertEqual(rect?.height, 34)
        XCTAssertEqual(rect?.width, 600)
    }

    func testSidebarIsTheLeftColumnBelowTheTypeBar() {
        let rect = TourTargetRect.rect(for: .sidebar, field: field, results: results, pinned: pinned, layout: tourLayout)
        XCTAssertEqual(rect?.minX, 100)
        XCTAssertEqual(rect?.width, 132)
        XCTAssertEqual(rect?.height, results.height - 34)
    }

    func testFirstRowSitsRightUnderTheTypeBarAndRightOfTheSidebar() {
        let rect = TourTargetRect.rect(for: .firstRow, field: field, results: results, pinned: pinned, layout: tourLayout)
        XCTAssertEqual(rect?.minX, 100 + 132)
        XCTAssertEqual(rect?.height, 56)
        XCTAssertEqual(rect?.maxY, results.maxY - 34 - 6)
    }

    func testPinButtonIsAtTheRightEndOfTheTypeBar() {
        let rect = TourTargetRect.rect(for: .pinButton, field: field, results: results, pinned: pinned, layout: tourLayout)
        XCTAssertEqual(rect?.maxX, results.maxX - 12)
        XCTAssertEqual(rect?.width, 28)
        XCTAssertEqual(rect?.midY, results.maxY - 34 / 2)
    }

    func testPinnedWindowIsItsOwnFrame() {
        XCTAssertEqual(TourTargetRect.rect(for: .pinnedWindow, field: field, results: results, pinned: pinned, layout: tourLayout), pinned)
    }

    func testMissingFramesYieldNil() {
        XCTAssertNil(TourTargetRect.rect(for: .typeBar, field: nil, results: nil, pinned: nil, layout: tourLayout))
        XCTAssertNil(TourTargetRect.rect(for: .pinnedWindow, field: field, results: results, pinned: nil, layout: tourLayout))
    }

    func testHighlightGrowsByPadding() {
        let rect = TourTargetRect.highlight(for: .searchField, field: field, results: results, pinned: pinned, layout: tourLayout)
        XCTAssertEqual(rect?.width, 600 + 16)
        XCTAssertEqual(rect?.height, 52 + 16)
    }

    func testScriptTargetsAndOrder() {
        XCTAssertEqual(TourScript.Step.allCases.count, 6)
        XCTAssertEqual(TourScript.Step.allCases.map(\.rawValue), [0, 1, 2, 3, 4, 5])
        for step in TourScript.Step.allCases {
            XCTAssertNotNil(step.target, "\(step) 必须指向某个控件")
            XCTAssertFalse(step.caption.isEmpty, "\(step) 必须有旁白：用户只看演示，得知道这一步在干什么")
        }
        XCTAssertEqual(TourScript.Step.pin.target, .pinButton)
        XCTAssertEqual(TourScript.Step.close.target, .pinnedWindow)
    }
}

final class TourCursorPointTests: XCTestCase {
    private let results = CGRect(x: 100, y: 200, width: 680, height: 470)
    private let field = CGRect(x: 100, y: 690, width: 680, height: 64)
    private let pinned = CGRect(x: 900, y: 200, width: 680, height: 400)

    func testSidebarCursorLandsOnTheMusicRow() throws {
        let point = try XCTUnwrap(TourTargetRect.point(for: .sidebar, field: field, results: results, pinned: pinned, layout: tourLayout))
        let sidebar = try XCTUnwrap(TourTargetRect.rect(for: .sidebar, field: field, results: results, pinned: pinned, layout: tourLayout))
        XCTAssertEqual(point.x, sidebar.midX, accuracy: 0.5)
        let expectedY = sidebar.maxY - 8
            - 1.5 * (32 + 2)
        XCTAssertEqual(point.y, expectedY, accuracy: 0.5)
        XCTAssertGreaterThan(point.y, sidebar.midY,
                             "屏幕坐标原点在左下：第 2 行在整列中心的**上方**（y 更大）。取中心就指到「影视库」去了")
    }

    func testTypeBarCursorLandsOnTheMusicSegment() throws {
        let point = try XCTUnwrap(TourTargetRect.point(for: .typeBar, field: field, results: results, pinned: pinned, layout: tourLayout))
        let bar = try XCTUnwrap(TourTargetRect.rect(for: .typeBar, field: field, results: results, pinned: pinned, layout: tourLayout))
        XCTAssertEqual(point.y, bar.midY, accuracy: 0.5)
        XCTAssertGreaterThan(point.x, bar.midX + 60, "「音乐」在第 8 段，明显在类型条中线右侧——取中心会点到「照片」")
        XCTAssertLessThan(point.x, bar.maxX, "不能点出类型条")
    }

    func testPinnedWindowCursorLandsOnTheCloseCorner() throws {
        let point = try XCTUnwrap(TourTargetRect.point(for: .pinnedWindow, field: field, results: results, pinned: pinned, layout: tourLayout))
        XCTAssertEqual(point.x, pinned.maxX - 18, accuracy: 0.5)
        XCTAssertEqual(point.y, pinned.maxY - 18, accuracy: 0.5)
    }

    func testMissingFrameYieldsNilPoint() {
        XCTAssertNil(TourTargetRect.point(for: .sidebar, field: nil, results: nil, pinned: nil, layout: tourLayout))
    }
}
