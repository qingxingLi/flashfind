import XCTest
@testable import FlashFindCore

@MainActor
final class CoreLifecycleTests: XCTestCase {

    private final class GenerationBridge: MyNASBridgeTransport {
        var processGeneration: Int = 1
        var responses: [String: [String: Any]] = [:]
        private(set) var calls: [String] = []

        func request(_ command: String, sourceID: String, queryID: String,
                     fields: [String: Any], event: (([String: Any]) -> Void)?) async throws -> [String: Any] {
            calls.append(command)
            guard let response = responses[command] else {
                throw FlashFindError.message("未预期的命令：\(command)")
            }
            return response
        }
    }

    private func readyProvider(_ bridge: GenerationBridge) async throws -> NASSearchProvider {
        bridge.responses["login"] = ["event": "authState", "state": "scopeReady", "isManager": false]
        bridge.responses["selectScope"] = ["event": "scopeState", "state": "scopeReady",
                                           "scopes": ["/示例共享"]]
        let subject = NASSearchProvider(
            bridge: bridge,
            config: NASSourceConfig(host: "192.168.1.96", port: 5001,
                                    username: "nasuser", scopes: ["/示例共享"]),
            port: 5001)
        try await subject.login(account: "nasuser", password: "p")
        _ = try await subject.selectScopes(["/示例共享"])
        XCTAssertTrue(subject.ready, "前置：应已就绪")
        return subject
    }

    func testHealthyConnectionIsNotMarkedStale() async throws {
        let bridge = GenerationBridge()
        let subject = try await readyProvider(bridge)

        XCTAssertFalse(subject.needsReconnectAfterCoreRestart, "代次没变就不该要求重连")
    }

    func testCoreRestartInvalidatesReadyState() async throws {
        let bridge = GenerationBridge()
        let subject = try await readyProvider(bridge)

        bridge.processGeneration = 2
        XCTAssertTrue(subject.needsReconnectAfterCoreRestart, "代次一变就必须要求重连")

        var states: [ProviderSearchState] = []
        var messages: [String] = []
        await subject.search("报告", queryID: UUID()) { event in
            states.append(event.state); messages.append(event.message ?? "")
        }

        XCTAssertFalse(subject.ready, "★ 核心重启后必须立刻掉回未连接，不能继续显示已连接")
        XCTAssertEqual(states, [.failed], "应如实报失败并说明原因，而不是发一次注定失败的请求")
        XCTAssertTrue(messages.first?.contains("重新连接") == true, "提示必须说清要重新连接：\(messages)")
        XCTAssertFalse(bridge.calls.contains("search"), "★ 明知无效还发搜索请求，是这次要修的行为")
    }

    func testStaleIsClearedAfterOneReport() async throws {
        let bridge = GenerationBridge()
        let subject = try await readyProvider(bridge)
        bridge.processGeneration = 2

        _ = await subject.searchCollecting("报告")
        XCTAssertFalse(subject.needsReconnectAfterCoreRestart, "复位后应同步到当前代次")
    }

    func testNeverConnectedSourceIsNotReportedAsRestarted() async throws {
        let bridge = GenerationBridge()
        let subject = NASSearchProvider(
            bridge: bridge,
            config: NASSourceConfig(host: "192.168.1.96", port: 5001,
                                    username: "nasuser", scopes: ["/示例共享"]),
            port: 5001)
        bridge.processGeneration = 7

        XCTAssertFalse(subject.needsReconnectAfterCoreRestart, "没连过就谈不上「失效」")
    }

    func testReconnectRebindsToCurrentGeneration() async throws {
        let bridge = GenerationBridge()
        let subject = try await readyProvider(bridge)
        bridge.processGeneration = 2
        _ = await subject.searchCollecting("报告")

        bridge.responses["login"] = ["event": "authState", "state": "scopeReady", "isManager": false]
        try await subject.login(account: "nasuser", password: "p")
        XCTAssertTrue(subject.ready)
        XCTAssertFalse(subject.needsReconnectAfterCoreRestart, "重连后应绑定到新的代次")

        bridge.processGeneration = 2
        XCTAssertFalse(subject.needsReconnectAfterCoreRestart)
    }
}

@MainActor
final class MyNASProcessBridgeTests: XCTestCase {

    func testExpectedCoreRevisionDeclared() {
        XCTAssertGreaterThan(MyNASProcessBridge.expectedCoreRevision, 0)
    }

    func testLoginKeepsFactsFromEarlierEventsOfTheSameRequest() async throws {
        let script = """
        id=$(printf '%s' "$line" | sed -E 's/.*"requestID":"([^"]+)".*/\\1/')
        printf '{"protocolVersion":1,"coreRevision":10,"requestID":"%s","sourceID":"src","queryID":"none","event":"sessionState","state":"authenticated","sessionPresent":true,"sessionSecret":"rt-abc","webFileURL":"https://nas.local:5666/"}\\n' "$id"
        printf '{"protocolVersion":1,"coreRevision":10,"requestID":"%s","sourceID":"src","queryID":"none","event":"authState","state":"authenticated","isManager":false}\\n' "$id"
        """
        let bridge = MyNASProcessBridge(executable: try fakeCore(script), stateDirectory: scratch)
        let result = try await bridge.command("login", sourceID: "src",
                                               fields: ["account": "", "password": ""])

        XCTAssertEqual(result["sessionSecret"] as? String, "rt-abc",
                       "★ 会话密钥（refresh token）丢了 ⇒ 用户每次启动都要重新授权")
        XCTAssertEqual(result["webFileURL"] as? String, "https://nas.local:5666/",
                       "★ 网页入口丢了 ⇒ 双击结果只能报「打不开」")
        XCTAssertEqual(result["state"] as? String, "authenticated",
                       "终止事件自己的字段仍以它为准")
        bridge.shutdown()
    }

    private var scratch: URL!

    override func setUpWithError() throws {
        scratch = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("ff2-bridge-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    private func fakeCore(_ body: String, waitsForStdin: Bool = true, linger: Bool = true) throws -> URL {
        let url = scratch.appendingPathComponent("fake-core")
        let prelude = waitsForStdin ? "read -r line" : ""
        let script = "#!/bin/sh\n\(prelude)\n\(body)\n" + (linger ? "sleep 5\n" : "")
        try script.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    func testMalformedJSONFailsRequestImmediately() async throws {
        let binary = try fakeCore("printf '{invalid json\\n'")
        let bridge = MyNASProcessBridge(executable: binary, stateDirectory: scratch)

        let started = Date()
        do {
            _ = try await bridge.command("discover", sourceID: "src")
            XCTFail("★ 坏 JSON 必须让请求失败；静默通过就是这次要修的 bug")
        } catch {
            XCTAssertTrue("\(error)".contains("通讯已损坏"),
                          "错误必须说清是通讯损坏，实际：\(error)")
        }
        let elapsed = Date().timeIntervalSince(started)
        XCTAssertLessThan(elapsed, 20, "★ 必须很快失败，而不是等 180 秒看门狗；实际 \(elapsed) 秒")
        bridge.shutdown()
    }

    func testCoreRevisionMismatchFailsFast() async throws {
        let binary = try fakeCore(
            "printf '{\"protocolVersion\":1,\"coreRevision\":1,\"requestID\":\"R1\",\"sourceID\":\"src\",\"queryID\":\"none\",\"event\":\"capabilities\"}\\n'")
        let bridge = MyNASProcessBridge(executable: binary, stateDirectory: scratch)

        do {
            _ = try await bridge.command("discover", sourceID: "src")
            XCTFail("版本不一致必须失败")
        } catch {
            XCTAssertTrue("\(error)".contains("版本不一致"), "实际：\(error)")
        }
        bridge.shutdown()
    }

    private func waitForGeneration(_ bridge: MyNASProcessBridge, above value: Int,
                                   attempts: Int) async throws {
        for _ in 0..<attempts {
            try await Task.sleep(nanoseconds: 100_000_000)
            if bridge.processGeneration > value { break }
        }
    }

    func testProcessGenerationAdvancesOnHelperExit() async throws {

        let binary = try fakeCore("exit 0", waitsForStdin: false)
        let bridge = MyNASProcessBridge(executable: binary, stateDirectory: scratch)

        let before = bridge.processGeneration
        try bridge.start()
        let afterStart = bridge.processGeneration
        XCTAssertGreaterThan(afterStart, before, "起新进程必须推进代次")

        try await waitForGeneration(bridge, above: afterStart, attempts: 50)
        XCTAssertGreaterThan(bridge.processGeneration, afterStart,
                             "★ 核心退出后必须推进代次，否则 Provider 会一直以为自己还连着")
        bridge.shutdown()
    }

    func testWatchdogFiresOnTheMainActor() async throws {

        let binary = try fakeCore(":")
        let bridge = MyNASProcessBridge(executable: binary, stateDirectory: scratch, watchdogSeconds: 1)

        var fired = false
        var firedOnMain: Bool?
        bridge.observeProtocol = { event in
            guard event["event"] as? String == "watchdogFired" else { return }
            fired = true
            firedOnMain = Thread.isMainThread
        }

        do {
            _ = try await bridge.command("discover", sourceID: "src")
            XCTFail("核心不回话时请求必须超时失败")
        } catch {
            XCTAssertTrue("\(error)".contains("没有响应"), "错误要说清是超时，实际：\(error)")
        }
        XCTAssertTrue(fired, "看门狗触发时应留下协议观测，否则线上定位不了「搜索卡住」")
        XCTAssertEqual(firedOnMain, true,
                       "★ 看门狗必须在 MainActor 上执行；跑到全局队列上就是这次要修的跨线程访问")
        bridge.shutdown()
    }

    func testStaleHelperOutputCannotAbortTheNewCore() async throws {
        let binary = try fakeCore("printf '{bad one\\n{bad two\\n'")
        let bridge = MyNASProcessBridge(executable: binary, stateDirectory: scratch)

        var corruptions: [String] = []
        bridge.observeProtocol = { event in
            guard event["event"] as? String == "protocolCorruption" else { return }
            corruptions.append(event["reason"] as? String ?? "")
        }

        _ = try? await bridge.command("discover", sourceID: "src")

        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertEqual(corruptions.count, 1,
                       "★ 旧代的坏帧不得再触发一次协议损坏；它会把新核心一起拆掉。实际：\(corruptions)")
        bridge.shutdown()
    }

    func testNewCoreOutputIsStillAcceptedAfterGenerationBump() async throws {

        let idExtract = "id=$(printf '%s' \"$line\" | sed -n 's/.*\"requestID\":\"\\([^\"]*\\)\".*/\\1/p')\n"
        let reply = "printf '{\"protocolVersion\":1,\"coreRevision\":\(MyNASProcessBridge.expectedCoreRevision),"
            + "\"requestID\":\"%s\",\"sourceID\":\"src\",\"queryID\":\"none\",\"event\":\"capabilities\"}\\n' \"$id\"\n"

        let gate = scratch.appendingPathComponent("exit-now")
        let gate2 = scratch.appendingPathComponent("exit-now-2")
        let mark = scratch.appendingPathComponent("first-run-done")
        let body = idExtract
            + "if [ -f \"\(mark.path)\" ]; then\n"
            + reply
            + "while [ ! -f \"\(gate2.path)\" ]; do sleep 0.05; done\n"
            + "else\n"
            + ": > \"\(mark.path)\"\n"
            + reply
            + "while [ ! -f \"\(gate.path)\" ]; do sleep 0.05; done\n"
            + "fi"
        let binary = try fakeCore(body, waitsForStdin: true, linger: false)
        let bridge = MyNASProcessBridge(executable: binary, stateDirectory: scratch, watchdogSeconds: 5)

        defer {
            try? Data().write(to: gate)
            try? Data().write(to: gate2)
            bridge.shutdown()
        }

        let first = try await bridge.command("discover", sourceID: "src")
        XCTAssertEqual(first["event"] as? String, "capabilities", "前置：第一代核心要能正常应答")
        let started = bridge.processGeneration

        try Data().write(to: gate)

        try await waitForGeneration(bridge, above: started, attempts: 200)
        XCTAssertGreaterThan(bridge.processGeneration, started, "前置：核心应已退出并推进代次")

        let second = try await bridge.command("discover", sourceID: "src")
        XCTAssertEqual(second["event"] as? String, "capabilities",
                       "★ 代次前进后就不认新一代的核心输出 —— 闸门做成了断路，请求只会石沉大海")
    }
}

@MainActor
private extension NASSearchProvider {

    func searchCollecting(_ text: String) async -> [(ProviderSearchState, String)] {
        var collected: [(ProviderSearchState, String)] = []
        await search(text, queryID: UUID()) { event in
            collected.append((event.state, event.message ?? ""))
        }
        return collected
    }
}
