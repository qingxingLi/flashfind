import XCTest
@testable import FlashFindCore

final class SearchWindowLiftTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let fieldHeight: CGFloat = 52
    private let gap: CGFloat = 10
    private let resultsHeight: CGFloat = 470

    private func field(y: CGFloat) -> CGRect {
        CGRect(x: 380, y: y, width: 680, height: fieldHeight)
    }

    func testResultsSitRightUnderTheFieldWhenTheyFit() {
        let plan = SearchWindowLift.plan(field: field(y: 600),
                                         resultsHeight: resultsHeight,
                                         gap: gap,
                                         screen: screen)
        XCTAssertEqual(plan.lifted, 0, "屏幕中上部放得下就一步都不动——动一下都是多余的抖动")
        XCTAssertEqual(plan.fieldY, 600, "搜索框留在用户设定的位置")
        XCTAssertEqual(plan.resultsY, 600 - gap - resultsHeight, accuracy: 0.5,
                       "★ 放得下也要给出结果的位置：结果上沿 = 搜索框下沿 + 空隙")
    }

    func testFieldNearTheBottomMovesTheWholeBlockTowardTheCenter() {
        let plan = SearchWindowLift.plan(field: field(y: 60),
                                         resultsHeight: resultsHeight,
                                         gap: gap,
                                         screen: screen)
        XCTAssertGreaterThan(plan.lifted, 0, "下方放不下，整块必须往上挪")
        XCTAssertEqual(plan.fieldY, plan.resultsY + gap + resultsHeight, accuracy: 0.5,
                       "结果上沿 = 搜索框下沿 + 空隙，两块不许重叠")
        let blockBottom = plan.resultsY
        let blockCenter = blockBottom + (fieldHeight + gap + resultsHeight) / 2
        XCTAssertEqual(blockCenter, screen.midY + screen.height * 0.06, accuracy: 1.0,
                       "整块中心 = 屏幕中心偏上 6% 屏高")
        XCTAssertGreaterThanOrEqual(plan.resultsY, screen.minY + SearchWindowLift.margin - 0.5)
        XCTAssertLessThanOrEqual(plan.fieldY + fieldHeight,
                                 screen.maxY - SearchWindowLift.margin + 0.5)
        XCTAssertGreaterThan(plan.resultsY, screen.minY + SearchWindowLift.margin + 100,
                             "★ 不再贴着屏幕下沿：那正是「挤在角落」的观感来源")
    }

    func testLiftNeverPushesTheFieldOffScreen() {
        let tall: CGFloat = 880
        let plan = SearchWindowLift.plan(field: field(y: 100),
                                         resultsHeight: tall,
                                         gap: gap,
                                         screen: screen)
        XCTAssertGreaterThan(plan.lifted, 0)
        XCTAssertEqual(plan.fieldY + fieldHeight,
                       screen.maxY - SearchWindowLift.margin, accuracy: 0.5,
                       "★ 顶到「距屏幕上沿留 12pt」为止：再抬就把输入框推出屏幕了")
        XCTAssertGreaterThanOrEqual(plan.resultsY, screen.minY + SearchWindowLift.margin - 0.5,
                                    "抬不动时兜底：结果留在可见区内，只允许它被裁")
    }
}
