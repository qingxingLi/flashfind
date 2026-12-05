import XCTest
@testable import FlashFindCore

final class PinnedWindowPlacementTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 87, width: 1470, height: 836)
    private let rowHeight: CGFloat = 56
    private let gap: CGFloat = 10
    private let fieldHeight: CGFloat = 64

    private func field(x: CGFloat = 395, y: CGFloat) -> CGRect {
        CGRect(x: x, y: y, width: 680, height: fieldHeight)
    }

    private func intrinsic(rows: Int) -> CGFloat {
        PinnedWindowPlacement.height(rows: rows, rowHeight: rowHeight)
    }

    private func overlaps(_ plan: PinnedWindowPlacement.Plan, field: CGRect) -> Bool {
        let window = CGRect(x: field.minX, y: plan.originY, width: SearchModuleLayout.pinnedWidth, height: plan.height)
        return window.intersects(field)
    }


    func testTallPinnedWindowShrinksInsteadOfSlidingUnderTheField() {
        let field = field(y: 625)
        let plan = PinnedWindowPlacement.plan(field: field,
                                              intrinsicHeight: intrinsic(rows: 200),
                                              rowHeight: rowHeight,
                                              offset: 0,
                                              screen: screen)
        XCTAssertFalse(plan.above, "下方收几行就放得下，不该翻到上方去")
        XCTAssertFalse(overlaps(plan, field: field),
                       "★ 钉住窗不许与搜索框重叠：重叠就是用户看到的「内容钻到搜索框下面」")
        XCTAssertLessThanOrEqual(plan.originY + plan.height, field.minY - gap,
                                 "窗口上沿要留在搜索框下沿之上（中间那 10pt 空隙不能吃掉）")
        XCTAssertGreaterThanOrEqual(plan.originY, screen.minY + PinnedWindowPlacement.margin,
                                    "下沿要留在屏幕可见区内")
        XCTAssertEqual(plan.visibleRows, 7, "按整行收，不能留半行")
        XCTAssertEqual(plan.height, intrinsic(rows: 7), accuracy: 0.5,
                       "高度必须正好是整数行算出来的值")
        XCTAssertLessThan(plan.height, intrinsic(rows: 200), "确实比理想高度矮")
    }

    func testSmallPinnedWindowKeepsItsIntrinsicHeight() {
        let field = field(y: 625)
        let plan = PinnedWindowPlacement.plan(field: field,
                                              intrinsicHeight: intrinsic(rows: 3),
                                              rowHeight: rowHeight,
                                              offset: 0,
                                              screen: screen)
        XCTAssertFalse(plan.above)
        XCTAssertEqual(plan.height, intrinsic(rows: 3), accuracy: 0.5,
                       "放得下就不许收行——收行会让「钉住」看起来像掉了内容")
        XCTAssertEqual(plan.originY, field.minY - gap - plan.height, accuracy: 0.5,
                       "贴着搜索框下沿 10pt")
        XCTAssertEqual(plan.visibleRows, 3)
    }


    func testPinnedWindowGoesAboveWhenNothingFitsBelow() {
        let field = field(y: 224)
        let plan = PinnedWindowPlacement.plan(field: field,
                                              intrinsicHeight: intrinsic(rows: 200),
                                              rowHeight: rowHeight,
                                              offset: 0,
                                              screen: screen)
        XCTAssertTrue(plan.above, "下方放不下一行时必须换到上方（用户 2026-10-28 定的第二条规矩）")
        XCTAssertEqual(plan.originY, field.maxY + gap, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(plan.originY, field.maxY + gap, "上方同样不许压住搜索框")
        XCTAssertEqual(plan.height, intrinsic(rows: 200), accuracy: 0.5,
                       "上方空间够，就别收行")
        XCTAssertLessThanOrEqual(plan.originY + plan.height,
                                 screen.maxY - PinnedWindowPlacement.margin + 0.5,
                                 "整块要留在可见区内")
    }

    func testPinnedWindowSitsBelowAFieldNearTheTop() {
        let field = field(y: 830)
        let plan = PinnedWindowPlacement.plan(field: field,
                                              intrinsicHeight: intrinsic(rows: 200),
                                              rowHeight: rowHeight,
                                              offset: 0,
                                              screen: screen)
        XCTAssertFalse(plan.above)
        XCTAssertEqual(plan.height, intrinsic(rows: 200), accuracy: 0.5)
        XCTAssertEqual(plan.originY, field.minY - gap - plan.height, accuracy: 0.5)
    }

    func testPinnedWindowMovesUpWhenBelowOnlyFitsASliver() {
        let field = field(y: 300)
        let plan = PinnedWindowPlacement.plan(field: field,
                                              intrinsicHeight: intrinsic(rows: 200),
                                              rowHeight: rowHeight,
                                              offset: 0,
                                              screen: screen)
        XCTAssertTrue(plan.above, "下方只够一行、上方空着一大片，这时该换到上方")
        XCTAssertEqual(plan.visibleRows, 8, "上方能放几行就放几行")
        XCTAssertGreaterThanOrEqual(plan.originY, field.maxY + gap)
        XCTAssertLessThanOrEqual(plan.originY + plan.height,
                                 screen.maxY - PinnedWindowPlacement.margin + 0.5)
    }


    func testStaggerOffsetIsCountedAsSpace() {
        let field = field(y: 625)
        let far = PinnedWindowPlacement.plan(field: field,
                                             intrinsicHeight: intrinsic(rows: 200),
                                             rowHeight: rowHeight,
                                             offset: 130,
                                             screen: screen)
        XCTAssertFalse(overlaps(far, field: field))
        XCTAssertGreaterThanOrEqual(far.originY, screen.minY + PinnedWindowPlacement.margin,
                                    "错开之后仍然整块在屏幕里")
        let near = PinnedWindowPlacement.plan(field: field,
                                              intrinsicHeight: intrinsic(rows: 200),
                                              rowHeight: rowHeight,
                                              offset: 0,
                                              screen: screen)
        XCTAssertLessThan(far.originY, near.originY, "错开量确实把窗口挪下去了")
    }


    func testDegenerateScreenKeepsOneRowAndNeverOverlaps() {
        let tiny = CGRect(x: 0, y: 0, width: 800, height: 200)
        let field = CGRect(x: 60, y: 68, width: 680, height: 64)
        let plan = PinnedWindowPlacement.plan(field: field,
                                              intrinsicHeight: intrinsic(rows: 200),
                                              rowHeight: rowHeight,
                                              offset: 0,
                                              screen: tiny)
        XCTAssertEqual(plan.visibleRows, 1, "退到只剩一行")
        XCTAssertEqual(plan.height, intrinsic(rows: 1), accuracy: 0.5)
        XCTAssertFalse(overlaps(plan, field: field), "退到只剩一行也不许压住搜索框")
    }


    func testHeightFormulaHasASingleSource() {
        let rows = (0..<40).map {
            SearchResult(id: "f\($0)", name: "f\($0).pdf", relativePath: "/Book/f\($0).pdf",
                         sourceID: "src1", sourceName: "来源", kind: "file", size: 1, localURL: nil)
        }
        let snapshot = PinnedResults(query: "x", rows: rows, totalMatched: 40, locationTitle: nil)
        for rows in [0, 1, 5, 9, 40] {
            XCTAssertEqual(snapshot.windowHeight(rowCount: rows, rowHeight: rowHeight),
                           PinnedWindowPlacement.height(rows: rows, rowHeight: rowHeight),
                           "行数 \(rows) 的窗口高度必须与摆位那边一致")
        }
        XCTAssertEqual(PinnedWindowPlacement.height(rows: 40, rowHeight: rowHeight),
                       PinnedWindowPlacement.height(rows: SearchModuleLayout.pinnedMaximumRows, rowHeight: rowHeight),
                       "超过上限就按上限算，别再长高")
    }


    func testFinalFrameComesFromPlanNotFromResultsWindow() {
        let field = field(y: 625)
        for rows in [3, 8, 9] {
            let plan = PinnedWindowPlacement.plan(field: field,
                                                  intrinsicHeight: intrinsic(rows: rows),
                                                  rowHeight: rowHeight,
                                                  offset: 0,
                                                  screen: screen)
            let frame = PinnedWindowPlacement.frame(field: field, plan: plan,
                                                    width: SearchModuleLayout.pinnedWidth,
                                                    offset: 0)
            XCTAssertEqual(frame.maxY, field.minY - gap, accuracy: 0.5,
                           "\(rows) 条：顶边必须接搜索框下沿")
            XCTAssertEqual(frame.height, plan.height, accuracy: 0.5)
            XCTAssertEqual(frame.minX, field.minX)
            XCTAssertFalse(frame.intersects(field), "\(rows) 条：不许压住搜索框")
        }
    }

    func testFinalFrameHonoursAboveAndStaggerOffset() {
        let field = field(y: 224)
        let offset: CGFloat = 26
        let plan = PinnedWindowPlacement.plan(field: field,
                                              intrinsicHeight: intrinsic(rows: 200),
                                              rowHeight: rowHeight,
                                              offset: offset,
                                              screen: screen)
        XCTAssertTrue(plan.above)

        let frame = PinnedWindowPlacement.frame(field: field, plan: plan,
                                                width: SearchModuleLayout.pinnedWidth,
                                                offset: offset)
        XCTAssertEqual(frame.minY, plan.originY, accuracy: 0.5)
        XCTAssertEqual(frame.minX, field.minX + offset, accuracy: 0.5,
                       "第二块以后的错开量不能被重新摆位抹掉")
        XCTAssertGreaterThanOrEqual(frame.minY, field.maxY + gap,
                                    "摆到上方时同样不许压住搜索框")
    }
}
