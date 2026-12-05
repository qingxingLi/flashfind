import XCTest
@testable import FlashFindCore

// MARK: - Core：系统弹窗白名单与坐标转换

final class SystemPromptDismissalCoreTests: XCTestCase {
    func testSystemPromptOwnerWhitelist() {
        let dialog = CGRect(x: 300, y: 300, width: 400, height: 200)
        for owner in SearchClickOutside.systemPromptOwnerNames {
            XCTAssertTrue(SearchClickOutside.isSystemPromptWindow(ownerName: owner,
                                                                  windowLayer: 100,
                                                                  windowBounds: dialog),
                          "\(owner) 应识别为系统授权弹窗")
            XCTAssertTrue(SearchClickOutside.isSystemPromptWindow(ownerName: owner,
                                                                  windowLayer: 0,
                                                                  windowBounds: dialog),
                          "部分授权弹窗跑在普通层 0，仍要识别")
            XCTAssertFalse(SearchClickOutside.isSystemPromptWindow(ownerName: owner,
                                                                   windowLayer: -1,
                                                                   windowBounds: dialog),
                           "桌面层不算可见弹窗")
        }
        XCTAssertFalse(SearchClickOutside.isSystemPromptWindow(ownerName: "Finder",
                                                               windowLayer: 100,
                                                               windowBounds: dialog))
        XCTAssertFalse(SearchClickOutside.isSystemPromptWindow(ownerName: nil,
                                                               windowLayer: 100,
                                                               windowBounds: dialog))
    }

    func testTinyAndStatusBarWindowsAreExcluded() {
        let tiny = CGRect(x: 10, y: 10, width: 1, height: 1)
        let menuBar = CGRect(x: 0, y: 0, width: 36, height: 24)
        XCTAssertFalse(SearchClickOutside.isSystemPromptWindow(ownerName: "SecurityAgent",
                                                               windowLayer: 100,
                                                               windowBounds: tiny),
                       "1×1 隐形窗不能让探测恒为 true")
        XCTAssertFalse(SearchClickOutside.isSystemPromptWindow(ownerName: "UserNotificationCenter",
                                                               windowLayer: 0,
                                                               windowBounds: menuBar),
                       "菜单栏小辅助窗不算授权弹窗")
    }

    func testAppKitToCGCoordinateConversion() {
        let p = SearchClickOutside.cgPoint(fromAppKit: CGPoint(x: 10, y: 20),
                                           primaryScreenHeight: 1000)
        XCTAssertEqual(p.x, 10)
        XCTAssertEqual(p.y, 980)

        let r = SearchClickOutside.cgRect(fromAppKit: CGRect(x: 5, y: 100, width: 200, height: 50),
                                          primaryScreenHeight: 1000)
        XCTAssertEqual(r.origin.x, 5)
        XCTAssertEqual(r.origin.y, 850)
        XCTAssertEqual(r.width, 200)
        XCTAssertEqual(r.height, 50)
    }

    func testSmallSystemPromptWindowExemptedButNormalWindowNot() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 1000)
        let small = CGRect(x: 300, y: 400, width: 400, height: 200)

        XCTAssertTrue(SearchClickOutside.blocksDismissal(ownerName: "SecurityAgent",
                                                         windowLayer: 100,
                                                         windowBounds: small, screen: screen),
                      "钥匙串密码框是小窗，也必须豁免")
        XCTAssertTrue(SearchClickOutside.blocksDismissal(ownerName: "UserNotificationCenter",
                                                         windowLayer: 100,
                                                         windowBounds: small, screen: screen),
                      "本地网络发现授权弹窗是小窗，也必须豁免")
        XCTAssertFalse(SearchClickOutside.blocksDismissal(ownerName: "Finder",
                                                          windowLayer: 100,
                                                          windowBounds: small, screen: screen),
                       "普通小窗不能被误判为遮罩")
        XCTAssertTrue(SearchClickOutside.blocksDismissal(ownerName: "Finder",
                                                         windowLayer: 100,
                                                         windowBounds: screen, screen: screen),
                      "全屏遮罩仍按原口径豁免")
    }
}

// MARK: - App 层接线结构守卫

final class SystemPromptDismissalAppWiringTests: XCTestCase {
    private func appSource(_ name: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent("Sources/FlashFind2App/\(name).swift")
        let source = try String(contentsOf: url, encoding: .utf8)
        return source.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
    }

    func testOverlayProbeConvertsCoordinatesAndDetectsSystemPrompt() throws {
        let probe = try appSource("ScreenOverlayProbe")
        XCTAssertTrue(probe.contains("SearchClickOutside.cgPoint(fromAppKit:"),
                      "点击点必须转换成 CG 坐标再比对窗口 bounds")
        XCTAssertTrue(probe.contains("SearchClickOutside.blocksDismissal(ownerName:"),
                      "必须走带 owner 名的新重载，小窗系统弹窗才能豁免")
        XCTAssertTrue(probe.contains("@MainActor enum ScreenOverlayProbe"),
                      "NSScreen 必须在主线程访问，编译器要锁死")
        XCTAssertTrue(probe.contains("static func hasVisibleSystemPrompt()"),
                      "缺了外部系统弹窗探测")
        XCTAssertTrue(probe.contains("frame.origin == .zero"),
                      "多屏下换算基准必须取 CG 原点屏，不能用焦点屏")
        XCTAssertTrue(probe.contains("SearchClickOutside.cgRect(fromAppKit: screen.frame"),
                      "屏幕矩形也要转 CG 坐标再做面积判定")
        XCTAssertTrue(probe.contains("kCGWindowAlpha"),
                      "全透明辅助窗必须过滤")
        let count = probe.components(separatedBy: "windowBounds: rect").count - 1
        XCTAssertGreaterThanOrEqual(count, 2,
                                    "两处探测都要传 windowBounds 做尺寸门槛")
    }

    func testRecoveryIsWiredOnlyOnSystemPromptResignation() throws {
        let app = try appSource("FlashFind2App")
        XCTAssertTrue(app.contains("NSApplication.didResignActiveNotification"),
                      "必须监听失活才能做异步弹窗回拉")
        XCTAssertTrue(app.contains("ScreenOverlayProbe.hasVisibleSystemPrompt()"),
                      "只在系统弹窗抢焦点时回拉，普通切应用不触发")
        XCTAssertTrue(app.contains("pollSystemPromptRecovery(before: before)"))
        XCTAssertTrue(app.contains("200_000_000"), "轮询间隔 200ms")
        XCTAssertTrue(app.contains("addingTimeInterval(30)"), "最多轮询 30 秒")
        XCTAssertTrue(app.contains("systemPromptRecoveryTask?.cancel()"),
                      "轮询任务必须去重取消，否则多弹窗并发抢焦点")
        XCTAssertTrue(app.contains("while !Task.isCancelled"),
                      "循环内要检查取消")
        let cancelCount = app.components(separatedBy: "systemPromptRecoveryTask?.cancel()").count - 1
        XCTAssertGreaterThanOrEqual(cancelCount, 2,
                                    "poll 前与 applicationDidBecomeActive 都要取消")
        XCTAssertTrue(app.contains("systemPromptFollowUpTask?.cancel()"),
                      "400ms 延迟回拉必须纳入取消链")
        XCTAssertTrue(app.contains(".flashFindPanelHidden"),
                      "用户主动收窗要取消尚未执行的延迟回拉")
        let followUpCancel = app.components(separatedBy: "systemPromptFollowUpTask?.cancel()").count - 1
        XCTAssertGreaterThanOrEqual(followUpCancel, 3,
                                    "recover/panelHidden/willTerminate 三处都要取消 followUp")

        let panel = try appSource("SearchPanelController")
        XCTAssertTrue(panel.contains("SystemPromptGuard.shared.noteExternalPrompt()"),
                      "点击系统弹窗时必须续期宽限窗")
    }

    func testKeychainReadAndSaveAreGuarded() throws {
        let sources = try appSource("AppModel+Sources")
        let guardCount = sources.components(separatedBy: "SystemPromptGuard.shared.around").count - 1
        XCTAssertGreaterThanOrEqual(guardCount, 3,
                                    "启动解锁 + 两处交互式读凭据都要包守卫")

        let wizard = try appSource("NASSourceWizardController")
        XCTAssertTrue(wizard.contains("SystemPromptGuard.shared.around"), "向导读已存密码要包守卫")
        XCTAssertTrue(wizard.contains("SystemPromptGuard.shared.begin()"), "保存密码要开守卫")
        XCTAssertTrue(wizard.contains("SystemPromptGuard.shared.end()"), "保存密码要关守卫")
        XCTAssertTrue(wizard.contains("bringPreferencesForwardAfterSystemPrompt()"),
                      "保存密码不触发 onInteractiveRead，必须显式回拉窗口")

        let guardSource = try appSource("SystemPromptGuard")
        XCTAssertTrue(guardSource.contains("depth > 0"), "守卫必须支持嵌套计数")
        XCTAssertTrue(guardSource.contains("func noteExternalPrompt()"))
    }

    func testOnboardingWindowIsIncludedInRecovery() throws {
        let restore = try appSource("WindowRestore")
        XCTAssertTrue(restore.contains("OnboardingWindow.shared.presentedWindow"),
                      "回拉窗口集合漏了引导窗")
        let onboarding = try appSource("OnboardingWindow")
        XCTAssertTrue(onboarding.contains("var presentedWindow: NSWindow?"),
                      "引导窗必须暴露可见窗口")
    }
}
