import XCTest
@testable import FlashFindCore

@MainActor
final class SearchSessionLifecycleTests: XCTestCase {

    private final class Bridge: MyNASBridgeTransport {
        var processGeneration: Int = 1
        var responses: [String: [String: Any]] = [:]
        var failures: Set<String> = []
        var onBatch: (() -> Void)?
        private(set) var calls: [String] = []
        func resetCalls() { calls.removeAll() }

        func request(_ command: String, sourceID: String, queryID: String,
                     fields: [String: Any], event: (([String: Any]) -> Void)?) async throws -> [String: Any] {
            calls.append(command)
            if failures.contains(command) { throw FlashFindError.message("\(command) 失败（注入）") }
            if command == "search" {
                event?(["event": "batch", "queryID": queryID, "sourceID": sourceID, "files": [[:]]])
                onBatch?()
            }
            guard let response = responses[command] else {
                throw FlashFindError.message("未预期的命令：\(command)")
            }
            return response
        }
    }

    private let scope = "/示例共享"

    private func readyProvider(_ bridge: Bridge) async throws -> NASSearchProvider {
        bridge.responses["discover"] = ["event": "capabilities"]
        bridge.responses["login"] = ["event": "authState", "state": "scopeReady", "isManager": false]
        bridge.responses["selectScope"] = ["event": "scopeState", "state": "scopeReady", "scopes": [scope]]
        bridge.responses["search"] = ["event": "terminal", "resultState": "completed",
                                      "isComplete": true, "cleanupState": "cleaned", "reportedTotal": 1]
        let subject = NASSearchProvider(
            bridge: bridge,
            config: NASSourceConfig(host: "192.168.1.96", port: 5001,
                                    username: "nasuser", scopes: [scope]),
            port: 5001)
        try await subject.login(account: "nasuser", password: "p")
        _ = try await subject.selectScopes([scope])
        XCTAssertTrue(subject.ready, "前置：应已就绪")
        return subject
    }


    func testHealthySearchLeavesACompleteTrail() async throws {
        let bridge = Bridge()
        let subject = try await readyProvider(bridge)

        await subject.search("报告", queryID: UUID()) { _ in }

        XCTAssertEqual(subject.lastSessionTrail, ["starting", "fetching", "stopping", "cleaning", "finished"],
                       "正常搜索的轨迹应当完整：轨迹=\(subject.lastSessionTrail)")
        XCTAssertTrue(subject.lastSessionRejected.isEmpty,
                      "不允许出现非法转移：\(subject.lastSessionRejected)")
    }

    func testTerminalStateCannotBeRevived() {
        let machine = SearchSessionMachine(session: SearchSession(queryID: UUID(), sourceID: "s"))
        XCTAssertTrue(machine.transition(to: .starting))
        XCTAssertTrue(machine.forceTerminal(.finished))
        XCTAssertFalse(machine.transition(to: .fetching), "已终结就不许再回到取结果")
        XCTAssertEqual(machine.rejected.count, 1)
        XCTAssertEqual(machine.state, .finished, "被拒的转移不得改变状态")
    }

    func testCleanupPendingIsOrphanedNotFinished() async throws {
        let bridge = Bridge()
        let subject = try await readyProvider(bridge)
        bridge.responses["search"] = ["event": "terminal", "resultState": "completed",
                                      "isComplete": true, "cleanupState": "pending", "reportedTotal": 1]

        await subject.search("报告", queryID: UUID()) { _ in }

        XCTAssertEqual(subject.lastSessionTrail.last, "orphaned",
                       "cleanup 没成功就不能记 finished：轨迹=\(subject.lastSessionTrail)")
    }

    func testTransportFailureAfterBatchesIsOrphaned() async throws {
        let bridge = Bridge()
        let subject = try await readyProvider(bridge)
        bridge.failures = ["search"]

        await subject.search("报告", queryID: UUID()) { _ in }

        XCTAssertEqual(subject.lastSessionTrail.last, "orphaned",
                       "任务已建就崩 ⇒ 记 orphaned：轨迹=\(subject.lastSessionTrail)")
    }

    func testCancelledSearchIsRecordedAsOrphaned() async throws {
        let bridge = Bridge()
        let subject = try await readyProvider(bridge)
        let id = UUID()
        bridge.onBatch = { subject.cancel(queryID: id) }

        await subject.search("报告", queryID: id) { _ in }

        XCTAssertEqual(subject.lastSessionTrail.last, "orphaned",
                       "任务已建时取消 ⇒ 记 orphaned：轨迹=\(subject.lastSessionTrail)")
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertTrue(bridge.calls.contains("cancel"), "取消必须真的发到设备侧：\(bridge.calls)")
    }


    func testQueryIDIsPassedThroughEndToEnd() async throws {
        let bridge = Bridge()
        let subject = try await readyProvider(bridge)
        let coordinator = SearchCoordinator(providers: [subject])
        let mine = UUID()
        var seen: [UUID] = []

        coordinator.search("报告", sources: nil, queryID: mine) { event in seen.append(event.queryID) }
        try await Task.sleep(nanoseconds: 200_000_000)

        XCTAssertTrue(coordinator.queryID == mine, "Coordinator 必须沿用调用方给的 queryID")
        XCTAssertTrue(seen.allSatisfy { $0 == mine },
                      "事件里的 queryID 必须就是调用方那个：\(seen.map(\.uuidString))")
    }


    func testCoreRestartRecoversAutomatically() async throws {
        let bridge = Bridge()
        let subject = try await readyProvider(bridge)
        var recovered = 0
        subject.autoReconnect = { provider in
            recovered += 1
            _ = try? await provider.discover()
            try? await provider.login(account: "nasuser", password: "p")
            return (try? await provider.selectScopes([self.scope])) ?? false
        }
        bridge.processGeneration = 2

        var states: [ProviderSearchState] = []
        await subject.search("报告", queryID: UUID()) { states.append($0.state) }

        XCTAssertEqual(recovered, 1, "核心重启后应当尝试一次自动恢复")
        XCTAssertFalse(states.contains(.failed), "自动恢复成功就不该报失败：\(states)")
        XCTAssertTrue(subject.ready, "恢复后应回到可搜索状态")
        XCTAssertFalse(subject.needsReconnectAfterCoreRestart, "代次应已同步到新核心")
    }

    func testWithoutHookItStillReportsNeedToReconnect() async throws {
        let bridge = Bridge()
        let subject = try await readyProvider(bridge)
        bridge.processGeneration = 2

        var states: [ProviderSearchState] = []
        var messages: [String] = []
        await subject.search("报告", queryID: UUID()) { states.append($0.state); messages.append($0.message ?? "") }

        XCTAssertFalse(subject.ready, "恢复不了就必须复位，不能继续显示已连接")
        XCTAssertEqual(states, [.failed])
        XCTAssertTrue(messages.first?.contains("重新连接") == true, "要说清该做什么：\(messages)")
    }

    func testFailedRecoveryIsNotRetriedOnEverySearch() async throws {
        let bridge = Bridge()
        let subject = try await readyProvider(bridge)
        var attempts = 0
        subject.autoReconnect = { _ in attempts += 1; return false }
        bridge.processGeneration = 2

        await subject.search("报告", queryID: UUID()) { _ in }
        await subject.search("报告", queryID: UUID()) { _ in }
        await subject.search("季度", queryID: UUID()) { _ in }

        XCTAssertEqual(attempts, 1,
                       "冷却窗口内不该反复重试登录（会把设备推进更深的退化窗口）：实际 \(attempts) 次")
    }

    func testAutoReconnectReplaysTheFullHandshake() async throws {
        let bridge = Bridge()
        let subject = try await readyProvider(bridge)
        subject.autoReconnect = { provider in
            await NASAutoReconnect.recover(provider) {
                NASAutoReconnect.Credential(account: provider.config.username, password: "p")
            }
        }
        bridge.processGeneration = 2
        bridge.resetCalls()

        var states: [ProviderSearchState] = []
        await subject.search("报告", queryID: UUID()) { states.append($0.state) }

        XCTAssertEqual(bridge.calls.prefix(3), ["discover", "login", "selectScope"],
                       "重放顺序必须是 discover → login → 绑定范围：\(bridge.calls)")
        XCTAssertTrue(subject.ready, "三步走完才谈得上恢复")
    }

    func testEmptyCredentialSkipsReconnect() async throws {
        let bridge = Bridge()
        let subject = try await readyProvider(bridge)
        var asked = 0
        subject.autoReconnect = { provider in
            asked += 1
            return await NASAutoReconnect.recover(provider) { nil }
        }
        bridge.processGeneration = 2
        bridge.resetCalls()

        await subject.search("报告", queryID: UUID()) { _ in }

        XCTAssertFalse(bridge.calls.contains("login"),
                       "没有凭据就不许发登录请求：\(bridge.calls)")
        XCTAssertEqual(asked, 1)
    }
}
