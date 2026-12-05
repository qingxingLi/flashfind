import XCTest
@testable import FlashFindCore

final class SearchPanelFixedSizeTests: XCTestCase {


    func testResultsListHeightIsFixedRegardlessOfRowCount() {
        let height = SearchModuleLayout.resultsListHeight(rowHeight: 56)
        let expected = CGFloat(SearchModuleLayout.resultsVisibleRows) * 56
            + SearchModuleLayout.resultsListPadding
            + SearchModuleLayout.resultsStatusBarHeight
        XCTAssertEqual(height, expected)
        XCTAssertEqual(height, 436, "7 行 × 56 + 留白 12 + 状态栏 32 = 436")
        XCTAssertEqual(SearchModuleLayout.resultsListHeight(rowHeight: 56), height)
    }

    func testResultsModuleHeightIncludesTypeBar() {
        XCTAssertEqual(SearchModuleLayout.resultsModuleHeight(rowHeight: 56),
                       SearchModuleLayout.typeBarHeight + SearchModuleLayout.resultsListHeight(rowHeight: 56))
        XCTAssertEqual(SearchModuleLayout.resultsModuleHeight(rowHeight: 56), 470)
    }

    func testStatusBarHeightIsReservedEvenWhenNotDrawn() {
        XCTAssertGreaterThan(SearchModuleLayout.resultsStatusBarHeight, 0,
                             "状态栏预留高度为 0 就等于没固定：有无状态栏会差出一条")
    }


    func testOuterStrokeIsDarkInLightAppearance() {
        let light = SearchGlassEdge.outer(dark: false)
        XCTAssertEqual(light.red, 0)
        XCTAssertEqual(light.green, 0)
        XCTAssertEqual(light.blue, 0)
        XCTAssertGreaterThanOrEqual(light.alpha, 0.20,
                                    "低于 20% 在纯白背景上几乎看不出边界（用户两次报的就是这个）")
    }

    func testOuterStrokeIsLightInDarkAppearance() {
        let dark = SearchGlassEdge.outer(dark: true)
        XCTAssertEqual(dark.red, 1)
        XCTAssertEqual(dark.green, 1)
        XCTAssertEqual(dark.blue, 1)
        XCTAssertGreaterThanOrEqual(dark.alpha, 0.12)
        XCTAssertNotEqual(dark, SearchGlassEdge.outer(dark: false))
    }

    func testInnerHighlightIsStrongerThanOuterStroke() {
        XCTAssertGreaterThan(SearchGlassEdge.innerHighlight(dark: false).alpha,
                             SearchGlassEdge.outer(dark: false).alpha)
        XCTAssertGreaterThan(SearchGlassEdge.innerHighlight(dark: true).alpha,
                             SearchGlassEdge.outer(dark: true).alpha)
        XCTAssertEqual(SearchGlassEdge.innerHighlightBottomAlpha, 0,
                       "高光收到 0：留一点会在下半圈描一圈白，深色上像个亮框")
    }

    func testStrokeWidthIsAtLeastOnePoint() {
        XCTAssertGreaterThanOrEqual(SearchGlassEdge.strokeWidth, 1)
        XCTAssertGreaterThan(SearchGlassEdge.highlightWidth, 0)
        XCTAssertLessThan(SearchGlassEdge.lensStrokeWidth, SearchGlassEdge.strokeWidth,
                          "跟随鼠标的遮罩比模块细：它一直在动，粗了会晃眼")
    }

    func testLensStrokeAlsoAdaptsToAppearance() {
        XCTAssertEqual(SearchGlassEdge.lens(dark: false).red, 0, "浅色下遮罩描边是深色")
        XCTAssertEqual(SearchGlassEdge.lens(dark: true).red, 1, "深色下是白色")
        XCTAssertNotEqual(SearchGlassEdge.lens(dark: true), SearchGlassEdge.lens(dark: false))
    }
}
