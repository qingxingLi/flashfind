import XCTest
@testable import FlashFindCore

final class TourDemoGeometryTests: XCTestCase {
    private let results = CGRect(x: 100, y: 200, width: 680, height: 470)

    private var layout: TourLayout {
        TourLayout(typeBarHeight: SearchModuleLayout.typeBarHeight,
                   sidebarWidth: SearchModuleLayout.sidebarWidth,
                   sidebarRowHeight: SearchModuleLayout.sidebarRowHeight,
                   sidebarRowSpacing: 2,
                   sidebarPadding: 8,
                   rowHeight: 56,
                   listPadding: SearchModuleLayout.resultsListPadding / 2,
                   pinSize: ResultsToolbarGeometry.pinButtonSize,
                   pinInset: ResultsToolbarGeometry.pinTrailingInset,
                   highlightPadding: 8,
                   typeSegmentCount: SearchTypeBar.entries.count,
                   musicSegmentIndex: 7,
                   typeBarInset: SearchModuleLayout.fieldInset - 8,
                   typeSegmentSpacing: 4,
                   musicLocationRow: 1,
                   fieldInsetForPinTrailing: SearchModuleLayout.fieldInset - 10)
    }

    func testDemoPinButtonMatchesSpotlightTarget() {
        let demoPin = ResultsToolbarGeometry.pinButton(inResults: results)
        let target = TourTargetRect.rect(for: .pinButton,
                                         field: nil, results: results, pinned: nil,
                                         layout: layout)
        XCTAssertEqual(demoPin, target,
                       "第 5 步的聚光灯/假鼠标必须落在演示面板真正画出来的图钉上")
    }

    func testPinButtonGeometryMatchesRealToolbar() {
        let pin = ResultsToolbarGeometry.pinButton(inResults: results)
        XCTAssertEqual(pin.maxX, results.maxX - (SearchModuleLayout.fieldInset - 10))
        XCTAssertEqual(pin.width, 28)
        XCTAssertEqual(pin.midY, results.maxY - SearchModuleLayout.typeBarHeight / 2)
        XCTAssertGreaterThanOrEqual(pin.minY, results.maxY - SearchModuleLayout.typeBarHeight,
                                    "图钉必须落在类型条带子里，不能掉到结果列表上")
        XCTAssertLessThanOrEqual(pin.maxY, results.maxY)
    }

    func testDemoPinnedWindowSitsDirectlyBelowTheField() {
        let screen = CGRect(x: 0, y: 87, width: 1470, height: 836)
        let field = CGRect(x: 395, y: 625, width: 680, height: 64)
        let size = CGSize(width: 680, height: 202)

        let pinned = TourDemoGeometry.pinnedWindow(field: field, size: size, visible: screen)

        XCTAssertEqual(pinned.maxY, field.minY - SearchModuleLayout.moduleGap, accuracy: 0.5,
                       "顶边接搜索框下沿，与真实钉住窗同一个式子")
        XCTAssertLessThan(pinned.maxY, screen.maxY - 100,
                          "★ 不许贴到屏幕可见区顶边（P1-3 的原始症状）")
        XCTAssertEqual(pinned.minX, field.minX)
        XCTAssertEqual(pinned.size, size)
    }

    func testDemoPinnedWindowClampsToVisibleBottom() {
        let screen = CGRect(x: 0, y: 87, width: 800, height: 200)
        let field = CGRect(x: 60, y: 160, width: 680, height: 64)
        let size = CGSize(width: 680, height: 202)

        let pinned = TourDemoGeometry.pinnedWindow(field: field, size: size, visible: screen)

        XCTAssertEqual(pinned.minY, screen.minY + PinnedWindowPlacement.margin, accuracy: 0.5,
                       "下方放不下时夹在可见区下沿，不能被推出屏幕")
    }
}
