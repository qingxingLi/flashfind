import XCTest
@testable import FlashFindCore

final class SearchClickOutsideTests: XCTestCase {
    private let field = CGRect(x: 100, y: 600, width: 680, height: 64)

    func testClickInsideTheSearchFieldNeverDismisses() {
        XCTAssertFalse(SearchClickOutside.shouldDismiss(click: CGPoint(x: 400, y: 630),
                                                        field: field,
                                                        otherVisibleWindows: []),
                       "点在输入框上收窗 = 用户点哪儿都没法输入")
    }

    func testClickOnTheFieldEdgeIsStillInside() {
        for point in [CGPoint(x: 100, y: 600), CGPoint(x: 779, y: 663)] {
            XCTAssertFalse(SearchClickOutside.shouldDismiss(click: point, field: field,
                                                            otherVisibleWindows: []),
                           "边缘点也算在窗口里（\(point)）")
        }
    }

    func testClickOnAnotherVisibleOwnWindowDoesNotDismiss() {
        let results = CGRect(x: 100, y: 120, width: 680, height: 470)
        XCTAssertFalse(SearchClickOutside.shouldDismiss(click: CGPoint(x: 400, y: 300),
                                                        field: field,
                                                        otherVisibleWindows: [results]),
                       "点在结果窗上不该把整组收起来（拆成两块窗之后最容易踩的一条）")
    }

    func testClickOutsideEveryWindowDismisses() {
        let results = CGRect(x: 100, y: 120, width: 680, height: 470)
        XCTAssertTrue(SearchClickOutside.shouldDismiss(click: CGPoint(x: 1000, y: 300),
                                                       field: field,
                                                       otherVisibleWindows: [results]),
                      "点桌面空白处必须收窗——这是这个浮窗唯一的关闭手势")
    }

    func testHiddenWindowIsNotInTheExemptListSoTheSamePointDismisses() {
        let hiddenResultsFrame = CGRect(x: 100, y: 120, width: 680, height: 470)
        let point = CGPoint(x: 400, y: 300)

        XCTAssertTrue(SearchClickOutside.shouldDismiss(click: point, field: field,
                                                       otherVisibleWindows: []),
                      "★ 隐藏窗口不许豁免点击：否则钉住之后搜索框正下方是一整片看不见的禁点区")
        XCTAssertFalse(SearchClickOutside.shouldDismiss(click: point, field: field,
                                                        otherVisibleWindows: [hiddenResultsFrame]),
                       "对照：同一点在窗口可见时确实该豁免——没有这条对照，上一条断言是聋的")
    }

    func testEmptyFramesFromClosingWindowsDoNotSwallowClicks() {
        XCTAssertTrue(SearchClickOutside.shouldDismiss(click: .zero, field: field,
                                                       otherVisibleWindows: [.zero, CGRect(x: 0, y: 0, width: 0, height: 800)]),
                      "退化/零宽窗口不该吃掉任何点击")
    }

    func testAnyOfSeveralVisibleWindowsExempts() {
        let pinned = CGRect(x: 620, y: 120, width: 680, height: 588)
        let settings = CGRect(x: 200, y: 200, width: 520, height: 520)
        XCTAssertFalse(SearchClickOutside.shouldDismiss(click: CGPoint(x: 700, y: 300),
                                                        field: field,
                                                        otherVisibleWindows: [pinned, settings]),
                       "多块钉住窗并排时，点在任意一块上都算「点自家窗口」")
    }

    func testClickOnAScreenCoveringOverlayDoesNotDismiss() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        XCTAssertFalse(SearchClickOutside.shouldDismiss(click: CGPoint(x: 700, y: 300),
                                                        field: field,
                                                        otherVisibleWindows: [],
                                                        overlayBlocksDismissal: true),
                       "★ 点落在截图遮罩上不许收窗：否则截图工具一开，闪寻自己先没了")
        XCTAssertTrue(SearchClickOutside.shouldDismiss(click: CGPoint(x: 700, y: 300),
                                                       field: field,
                                                       otherVisibleWindows: [],
                                                       overlayBlocksDismissal: false),
                      "对照：同一位置若底下是普通窗口，就该收窗——否则上一条断言是聋的")

        XCTAssertTrue(SearchClickOutside.blocksDismissal(windowLayer: 1498,
                                                         windowBounds: screen,
                                                         screen: screen),
                      "盖满整屏 + 层级在常驻元素之上 = 截图遮罩")
        XCTAssertFalse(SearchClickOutside.blocksDismissal(windowLayer: 0,
                                                          windowBounds: screen,
                                                          screen: screen),
                       "别的 App 的全屏窗口层级是 0：点它就该收窗（那是「点了外面」）")
        XCTAssertFalse(SearchClickOutside.blocksDismissal(windowLayer: 25,
                                                          windowBounds: CGRect(x: 0, y: 870, width: 1440, height: 30),
                                                          screen: screen),
                       "菜单栏那条层级虽高，但盖不满屏幕 —— 点它得照常收窗")
        XCTAssertFalse(SearchClickOutside.blocksDismissal(windowLayer: 20,
                                                          windowBounds: screen,
                                                          screen: screen),
                       "程序坞那块常驻全屏窗口（层级 20）不许被当成截图遮罩")
    }
}
