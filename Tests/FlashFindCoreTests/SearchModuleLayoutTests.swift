import XCTest
@testable import FlashFindCore

final class SearchModuleLayoutTests: XCTestCase {

    func testOnlyTheFieldModuleWhenThereIsNothingToShow() {
        XCTAssertFalse(SearchModuleLayout.showsContentModule(hasQuery: false,
                                                             hasOpenFailure: false),
                       "★ 没搜索、也没出错时不该出现第二块——那正是「胶囊四周还有遮罩」的来源")
    }

    func testContentModuleAppearsForEveryKindOfContent() {
        XCTAssertTrue(SearchModuleLayout.showsContentModule(hasQuery: true,
                                                            hasOpenFailure: false),
                      "有结果就要有结果模块")
        XCTAssertTrue(SearchModuleLayout.showsContentModule(hasQuery: false,
                                                            hasOpenFailure: true),
                      "打开失败的提示条不许被裁掉")
    }

    func testGapIsWideEnoughToReadAsTwoModules() {
        XCTAssertGreaterThan(SearchModuleLayout.moduleGap, 0,
                             "没有缝隙就还是一块玻璃，只是中间多了条线")
        XCTAssertLessThan(SearchModuleLayout.moduleGap, SearchModuleLayout.moduleRadius,
                          "缝隙比圆角还宽就不像一个窗口里的两块了")
    }

    func testModulesShareOneRadius() {
        XCTAssertEqual(SearchModuleLayout.moduleRadius, 20,
                       "改圆角要连着改行内遮罩与参考图观感，别顺手调")
    }

    func testRowLensRadiusIsSmallerThanModuleRadius() {
        XCTAssertLessThan(SearchModuleLayout.rowLensRadius, SearchModuleLayout.moduleRadius)
        XCTAssertLessThan(SearchModuleLayout.rowLensInset, SearchModuleLayout.rowLensRadius,
                          "内缩大于圆角时，遮罩会离开行边缘太远，看着像浮在中间")
    }
}
