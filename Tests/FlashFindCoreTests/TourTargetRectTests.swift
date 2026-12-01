import XCTest
@testable import FlashFindCore

/// 聚光灯高亮的几何换算。
///
/// 画偏了不会报错，只会"箭头指在空白处"，用户以为软件坏了 —— 所以期望值写死数字，
/// 任何布局常量漂移都会让它红。
final class TourTargetRectTests: XCTestCase {
    // 屏幕坐标（原点左下）：结果窗 600×400，左下角 (100, 200)
    private let results = CGRect(x: 100, y: 200, width: 600, height: 400)
    private let field = CGRect(x: 100, y: 620, width: 600, height: 52)
    private let pinned = CGRect(x: 800, y: 200, width: 600, height: 300)

    func testSearchFieldIsTheWholeWindow() {
        XCTAssertEqual(TourTargetRect.rect(for: .searchField, field: field, results: results, pinned: pinned), field)
    }

    func testTypeBarIsTheTopStripOfResults() {
        let rect = TourTargetRect.rect(for: .typeBar, field: field, results: results, pinned: pinned)
        XCTAssertEqual(rect?.minY, results.maxY - TourLayout.typeBarHeight)
        XCTAssertEqual(rect?.height, TourLayout.typeBarHeight)
        XCTAssertEqual(rect?.width, 600)
    }

    func testSidebarIsTheLeftColumnBelowTheTypeBar() {
        let rect = TourTargetRect.rect(for: .sidebar, field: field, results: results, pinned: pinned)
        XCTAssertEqual(rect?.minX, 100)
        XCTAssertEqual(rect?.width, 132)
        XCTAssertEqual(rect?.height, results.height - TourLayout.typeBarHeight)
    }

    func testFirstRowSitsRightUnderTheTypeBarAndRightOfTheSidebar() {
        let rect = TourTargetRect.rect(for: .firstRow, field: field, results: results, pinned: pinned)
        XCTAssertEqual(rect?.minX, 100 + 132)
        XCTAssertEqual(rect?.height, 56)
        XCTAssertEqual(rect?.maxY, results.maxY - TourLayout.typeBarHeight - 6)
    }

    func testPinButtonIsAtTheRightEndOfTheTypeBar() {
        let rect = TourTargetRect.rect(for: .pinButton, field: field, results: results, pinned: pinned)
        XCTAssertEqual(rect?.maxX, results.maxX - 10)
        XCTAssertEqual(rect?.width, 28)
        XCTAssertEqual(rect?.midY, results.maxY - TourLayout.typeBarHeight / 2)
    }

    func testPinnedWindowIsItsOwnFrame() {
        XCTAssertEqual(TourTargetRect.rect(for: .pinnedWindow, field: field, results: results, pinned: pinned), pinned)
    }

    /// 缺窗口 frame 时返回 nil（调用方就不画高亮，而不是画在 (0,0)）。
    func testMissingFramesYieldNil() {
        XCTAssertNil(TourTargetRect.rect(for: .typeBar, field: nil, results: nil, pinned: nil))
        XCTAssertNil(TourTargetRect.rect(for: .pinnedWindow, field: field, results: results, pinned: nil))
    }

    func testHighlightGrowsByPadding() {
        let rect = TourTargetRect.highlight(for: .searchField, field: field, results: results, pinned: pinned)
        XCTAssertEqual(rect?.width, 600 + 16)
        XCTAssertEqual(rect?.height, 52 + 16)
    }

    /// 剧本每一步都必须指向一个具体控件（第一步除外），且顺序就是演出的顺序。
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

/// 假鼠标的落点：必须落在**具体那个控件**上，不是高亮块的几何中心。
///
/// 2026-11-30 报障（用户原话）：「第二部位置应点击音乐，虚拟鼠标没有点击音乐位置；
/// 类型应点击音乐，虚拟鼠标点击了照片」。根因是侧栏高亮是整列、类型条是整条，
/// 取中心就会落到「影视库」和「照片」上。
final class TourCursorPointTests: XCTestCase {
    private let results = CGRect(x: 100, y: 200, width: 680, height: 470)
    private let field = CGRect(x: 100, y: 690, width: 680, height: 64)
    private let pinned = CGRect(x: 900, y: 200, width: 680, height: 400)

    /// 侧栏：应落在「音乐库」那一行（第 2 行），而不是整列中心。
    func testSidebarCursorLandsOnTheMusicRow() throws {
        let point = try XCTUnwrap(TourTargetRect.point(for: .sidebar, field: field, results: results, pinned: pinned))
        let sidebar = try XCTUnwrap(TourTargetRect.rect(for: .sidebar, field: field, results: results, pinned: pinned))
        XCTAssertEqual(point.x, sidebar.midX, accuracy: 0.5)
        // 第 2 行（index 1）的中心：从侧栏顶部往下 padding + 1.5 行
        let expectedY = sidebar.maxY - TourLayout.sidebarPadding
            - 1.5 * (TourLayout.sidebarRowHeight + TourLayout.sidebarRowSpacing)
        XCTAssertEqual(point.y, expectedY, accuracy: 0.5)
        XCTAssertGreaterThan(point.y, sidebar.midY,
                             "屏幕坐标原点在左下：第 2 行在整列中心的**上方**（y 更大）。取中心就指到「影视库」去了")
    }

    /// 类型条：应落在「音乐」那一段，而不是整条中心（那里是「照片/视频」）。
    func testTypeBarCursorLandsOnTheMusicSegment() throws {
        let point = try XCTUnwrap(TourTargetRect.point(for: .typeBar, field: field, results: results, pinned: pinned))
        let bar = try XCTUnwrap(TourTargetRect.rect(for: .typeBar, field: field, results: results, pinned: pinned))
        XCTAssertEqual(point.y, bar.midY, accuracy: 0.5)
        XCTAssertGreaterThan(point.x, bar.midX + 60, "「音乐」在第 8 段，明显在类型条中线右侧——取中心会点到「照片」")
        XCTAssertLessThan(point.x, bar.maxX, "不能点出类型条")
    }

    /// 钉住窗：应落在右上角那个 ×。
    func testPinnedWindowCursorLandsOnTheCloseCorner() throws {
        let point = try XCTUnwrap(TourTargetRect.point(for: .pinnedWindow, field: field, results: results, pinned: pinned))
        XCTAssertEqual(point.x, pinned.maxX - 18, accuracy: 0.5)
        XCTAssertEqual(point.y, pinned.maxY - 18, accuracy: 0.5)
    }

    /// 缺 frame 时返回 nil（调用方回落到屏幕中心，不在 (0,0) 乱点）。
    func testMissingFrameYieldsNilPoint() {
        XCTAssertNil(TourTargetRect.point(for: .sidebar, field: nil, results: nil, pinned: nil))
    }
}
