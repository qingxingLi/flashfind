import XCTest
@testable import FlashFindCore

final class OfflineLocationDecisionTests: XCTestCase {

    private let configs = [("cfg-1", "cfg1"), ("cfg-2", "cfg2")]

    func testOfflineTargetNeedsConnectionButReadyOrUnrestrictedDoesNot() {
        XCTAssertTrue(OfflineLocationDecision.shouldConnectNow(
            targetSourceID: "cfg1", configs: configs, readyByConfigID: ["cfg-1": false]),
                      "选了没连上的位置必须当场连，不能只设限定就走人")
        XCTAssertFalse(OfflineLocationDecision.shouldConnectNow(
            targetSourceID: "cfg1", configs: configs, readyByConfigID: ["cfg-1": true]))
        XCTAssertFalse(OfflineLocationDecision.shouldConnectNow(
            targetSourceID: nil, configs: configs, readyByConfigID: [:]),
                       "不限定位置时没有要连的来源")
    }

    func testIsSourceReadyUsesConfigIDNotSourceID() {
        XCTAssertTrue(OfflineLocationDecision.isSourceReady(
            sourceID: "cfg1", configs: configs, readyByConfigID: ["cfg-1": true]))
        XCTAssertFalse(OfflineLocationDecision.isSourceReady(
            sourceID: "cfg1", configs: configs, readyByConfigID: ["cfg1": true]),
                       "就绪状态的键是配置 id，不是协议 sourceID")
        XCTAssertFalse(OfflineLocationDecision.isSourceReady(
            sourceID: "cfg1", configs: configs, readyByConfigID: [:]),
                       "字典里没有就是没就绪，不许默认当成已连接")
        XCTAssertFalse(OfflineLocationDecision.isSourceReady(
            sourceID: "unknown", configs: configs, readyByConfigID: ["cfg-1": true]),
                       "配置里没有的来源不许当成已就绪")
    }

    func testCommandSourceReadyRespectsDemoGate() {
        XCTAssertTrue(OfflineLocationDecision.readyForCommandSource(
            configID: "cfg-1", readyByConfigID: ["cfg-1": true], demoSourcesActive: false))
        XCTAssertFalse(OfflineLocationDecision.readyForCommandSource(
            configID: "cfg-1", readyByConfigID: ["cfg-1": false], demoSourcesActive: false))
        XCTAssertFalse(OfflineLocationDecision.readyForCommandSource(
            configID: "cfg-1", readyByConfigID: [:], demoSourcesActive: false))
        XCTAssertTrue(OfflineLocationDecision.readyForCommandSource(
            configID: "cfg-1", readyByConfigID: [:], demoSourcesActive: true),
                      "demo 例外必须显式走 AppEnvironment 的门——这里只认传进来的那个值")
    }

    func testUserInitiatedPathPromptsOTPInteractively() {
        XCTAssertTrue(OfflineLocationDecision.shouldPromptOTPInteractively(isUserInitiated: true),
                      "设备要动态码必须当场弹框，不能等用户再点一次登录")
        XCTAssertFalse(OfflineLocationDecision.shouldPromptOTPInteractively(isUserInitiated: false))
    }

    func testConnectionWarningNamesTheReason() {
        XCTAssertEqual(OfflineLocationDecision.connectionWarning(connectStarted: true, displayName: "家庭 NAS"),
                       "正在连接 家庭 NAS…")
        XCTAssertEqual(OfflineLocationDecision.connectionWarning(connectStarted: false, displayName: "家庭 NAS"),
                       "家庭 NAS 未连接，请先在设置里登录")
    }
}
