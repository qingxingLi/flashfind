import XCTest
@testable import FlashFindCore

final class SettingsIATests: XCTestCase {

    func testSettingsPaneHasAtMostFourPages() {
        XCTAssertLessThanOrEqual(SettingsPane.allCases.count, 4,
                                 "设置的一级导航必须压到四页以内")
        XCTAssertEqual(SettingsPane.allCases.map(\.rawValue), ["通用", "搜索", "AI", "高级"])
    }

    func testAIIsItsOwnPaneAndSitsBeforeAdvanced() {
        let titles = SettingsPane.allCases.map(\.rawValue)
        guard let ai = titles.firstIndex(of: "AI"),
              let advanced = titles.firstIndex(of: "高级") else {
            return XCTFail("「AI」与「高级」都该是一级页，实际：\(titles)")
        }
        XCTAssertLessThan(ai, advanced, "AI 页要排在「高级」前面：正式功能不该排在诊断之后")
    }

    func testSourcesAreNotItsOwnPaneAnymore() {
        let titles = Set(SettingsPane.allCases.map(\.rawValue))
        XCTAssertFalse(titles.contains("搜索来源"),
                       "来源列表已并入「搜索」页，不该再有独立一级页")
    }

    func testSettingsPaneExcludesPermissionAppearanceAndAbout() {
        let titles = Set(SettingsPane.allCases.map(\.rawValue))
        for removed in ["权限", "外观", "关于"] {
            XCTAssertFalse(titles.contains(removed),
                           "「\(removed)」不该再是一级页面：权限/外观已并入通用，关于走独立面板")
        }
    }

    private func source(scopes: [String] = ["/示例共享文件夹", "/项目资料"],
                        host: String = "192.0.2.96", username: String = "nasuser",
                        enabled: Bool = true) -> NASSourceConfig {
        NASSourceConfig(name: "公司 NAS", vendor: .synology,
                        host: host, port: 5001, username: username, scopes: scopes, enabled: enabled)
    }

    func testReadySourceRowHasNoActionButton() {
        let row = NASSourceRowModel.make(config: source(), status: NASSourceStatus(), ready: true)
        XCTAssertNil(row.action, "正常连接的来源不该出现按钮")
        XCTAssertEqual(row.detail, "群晖 · 已连接")
        XCTAssertEqual(row.locations, "示例共享文件夹、项目资料")
        XCTAssertEqual(row.health, .ready)
        XCTAssertTrue(row.enabled)
    }

    func testDisabledSourceRowHasNoActionButKeepsLocations() {
        let row = NASSourceRowModel.make(config: source(enabled: false), status: NASSourceStatus(), ready: false)
        XCTAssertNil(row.action, "用户主动关闭的来源不给操作按钮")
        XCTAssertEqual(row.detail, "已关闭")
        XCTAssertFalse(row.enabled)

        XCTAssertEqual(row.locations, "示例共享文件夹、项目资料")
    }

    private func status(health: NASSourceHealth, action: NASSourceRequiredAction?, message: String = "",
                        needsOTP: Bool = false) -> NASSourceStatus {
        var s = NASSourceStatus()
        s.health = health; s.requiredAction = action; s.message = message
        s.needsOTP = needsOTP
        return s
    }

    func testOfflineSourceRowOffersRetry() {
        let row = NASSourceRowModel.make(config: source(), status: status(health: .offline, action: .retry), ready: false)
        XCTAssertEqual(row.action, .retry)
        XCTAssertEqual(row.detail, "无法连接")
        XCTAssertEqual(row.action?.buttonTitle, "重试")
    }

    func testNeedsLoginSourceRowOffersLogin() {
        let long = ReconnectEntryState.missingStoredReason
        let row = NASSourceRowModel.make(config: source(),
                                        status: status(health: .needsAttention, action: .login, message: long),
                                        ready: false)
        XCTAssertEqual(row.action, .login)
        XCTAssertEqual(row.detail, "需要重新登录")
        XCTAssertEqual(row.action?.buttonTitle, "登录")
    }

    func testOTPRequiredSourceRowSaysItNeedsACodeNotALogin() {
        let row = NASSourceRowModel.make(config: source(),
                                        status: status(health: .needsAttention, action: .login,
                                                       message: "设备要求动态码", needsOTP: true),
                                        ready: false)
        XCTAssertEqual(row.action, .login, "按钮还是「登录」：点它才会弹动态码输入框")
        XCTAssertEqual(row.detail, "需要输入动态码",
                       "要动态码时不能说「需要重新登录」——那句话在说密码没了")
    }

    func testIncompleteConfigurationOffersContinueSetup() {
        let notConfigured = NASSourceRowModel.make(
            config: source(host: "", username: ""), status: NASSourceStatus(), ready: false)
        XCTAssertEqual(notConfigured.action, .continueSetup)
        XCTAssertEqual(notConfigured.detail, "需要填写地址与账号")

        let noScopes = NASSourceRowModel.make(
            config: source(scopes: []), status: NASSourceStatus(), ready: true)
        XCTAssertEqual(noScopes.action, .continueSetup)
        XCTAssertEqual(noScopes.detail, "需要选择搜索位置")

        let cert = NASSourceRowModel.make(
            config: source(), status: status(health: .needsAttention, action: .continueSetup), ready: false)
        XCTAssertEqual(cert.action, .continueSetup)
        XCTAssertEqual(cert.action?.buttonTitle, "继续设置")
    }

    func testRowDetailStaysShortAndNeverDumpsTheRawMessage() {
        let long = "读取共享目录失败：" + String(repeating: "很长的原因", count: 8)
        let row = NASSourceRowModel.make(
            config: source(),
            status: status(health: .needsAttention, action: .continueSetup, message: long),
            ready: false)
        XCTAssertNotEqual(row.detail, long, "列表行不该直接显示完整的原因文本")
        XCTAssertLessThanOrEqual(row.detail.count, 12, "行上的状态语必须短：\(row.detail)")
    }

    func testConnectingSourceRowHasNoButton() {
        let row = NASSourceRowModel.make(
            config: source(), status: status(health: .connecting, action: nil), ready: false)
        XCTAssertNil(row.action)
        XCTAssertEqual(row.detail, "正在连接…")
    }

    func testPlainNotConnectedStillOffersRetry() {
        let row = NASSourceRowModel.make(
            config: source(), status: status(health: .offline, action: nil), ready: false)
        XCTAssertEqual(row.action, .retry)
        XCTAssertEqual(row.detail, "未连接")
    }

    func testEveryRequiredActionHasAButtonTitle() {
        let titles = [NASSourceRequiredAction.retry, .login, .continueSetup].map(\.buttonTitle)
        XCTAssertEqual(titles, ["重试", "登录", "继续设置"])
    }

    func testScopeDisplayNameStripsTheLeadingSlash() {
        XCTAssertEqual(NASSourceRowModel.scopeDisplayName("/项目资料"), "项目资料")
        XCTAssertEqual(NASSourceRowModel.scopeDisplayName("项目资料"), "项目资料")
    }

    func testVendorShortTitleIsUsedOnTheRow() {
        XCTAssertEqual(NASSourceConfig.Vendor.synology.shortTitle, "群晖")
        XCTAssertFalse(NASSourceConfig.Vendor.synology.shortTitle.contains("Synology"),
                       "行上不该出现品牌英文全称")
    }

    func testExperimentalSourcesDefaultsOffAndGatesTheVendorList() {
        XCTAssertFalse(ExperimentalSources.resolve(stored: nil), "没设过必须是关")
        XCTAssertFalse(ExperimentalSources.resolve(stored: false))
        XCTAssertTrue(ExperimentalSources.resolve(stored: true))

        XCTAssertEqual(ExperimentalSources.vendors(includingExperimental: false),
                       [.synology, .fnos, .openlist],
                       "关着的时候给正式开放的三项")

        XCTAssertEqual(ExperimentalSources.vendors(includingExperimental: true),
                       [.synology, .fnos, .openlist, .qnap, .ugreen, .webdav],
                       "打开以后给出的是核心认得的类型，不是全部枚举值")
    }

    func testDiagnosticsSummaryReportsFactsOnly() {
        let usable = ConnectionDiagnostics.summary(config: source(), status: NASSourceStatus(), ready: true)
        XCTAssertEqual(usable.map(\.title), ["参与搜索", "连接", "搜索位置", "搜索"])
        XCTAssertTrue(usable.allSatisfy(\.ok), "正常来源的每一行都应为 ok")

        var offline = NASSourceStatus()
        offline.health = .offline
        let broken = ConnectionDiagnostics.summary(
            config: source(scopes: []), status: offline, ready: false)
        let search = broken.first { $0.title == "搜索" }
        XCTAssertEqual(search?.value, "不可用")
        XCTAssertEqual(search?.ok, false)
        let connection = broken.first { $0.title == "连接" }
        XCTAssertEqual(connection?.value, "未连接")
    }

    func testDiagnosticsFlagsDisabledSource() {
        let lines = ConnectionDiagnostics.summary(
            config: source(enabled: false), status: NASSourceStatus(), ready: false)
        XCTAssertEqual(lines.first { $0.title == "参与搜索" }?.value, "已关闭")
    }
}
