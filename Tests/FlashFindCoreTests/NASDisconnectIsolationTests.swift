import XCTest
@testable import FlashFindCore

@MainActor final class NASDisconnectIsolationTests: XCTestCase {

    private final class IsolationBridge: MyNASBridgeTransport {
        struct Call: Equatable { let command: String; let sourceID: String }

        private(set) var calls: [Call] = []
        private(set) var processGeneration = 3
        private(set) var loginCount = 0

        func bumpGeneration() { processGeneration += 1 }

        func calls(_ command: String, for sourceID: String) -> [Call] {
            calls.filter { $0.command == command && $0.sourceID == sourceID }
        }
        func hasCall(_ command: String, for sourceID: String) -> Bool {
            !calls(command, for: sourceID).isEmpty
        }

        private var heldSearch: Set<String> = []
        private var searchWaiters: [String: [CheckedContinuation<Void, Never>]] = [:]

        private var reconnectStarted = false
        private var reconnectWaiter: CheckedContinuation<Void, Never>?
        private var holdReconnect = false

        func holdSearch(_ sourceID: String) { heldSearch.insert(sourceID) }
        func holdReconnectHook() { holdReconnect = true }

        func releaseSearch(_ sourceID: String) {
            heldSearch.remove(sourceID)
            let waiters = searchWaiters[sourceID] ?? []
            searchWaiters[sourceID] = []
            for waiter in waiters { waiter.resume() }
        }
        func releaseReconnectHook() {
            holdReconnect = false
            reconnectWaiter?.resume()
            reconnectWaiter = nil
        }

        func request(_ command: String, sourceID: String, queryID: String,
                     fields: [String: Any], event: (([String: Any]) -> Void)?) async throws -> [String: Any] {
            calls.append(Call(command: command, sourceID: sourceID))
            switch command {
            case "discover":
                return ["event": "capabilities"]
            case "confirmTrust":
                return ["event": "capabilities"]
            case "login":
                loginCount += 1
                return ["state": "scopeReady"]
            case "selectScope":
                return ["state": "scopeReady"]
            case "listShares":
                return ["event": "batch", "shares": ["/share"]]
            case "search":
                if heldSearch.contains(sourceID) {
                    await withCheckedContinuation { (continue_: CheckedContinuation<Void, Never>) in
                        searchWaiters[sourceID, default: []].append(continue_)
                    }
                }

                event?(["event": "batch", "queryID": queryID, "sourceID": sourceID,
                        "files": [["id": sourceID + ":1", "path": "/share/a.txt", "name": "a.txt",
                                   "fileType": "file", "sourceID": sourceID]]])
                return ["resultState": "completed", "isComplete": true,
                        "cleanupState": "cleaned", "reportedTotal": 1]
            case "cancel":
                return ["event": "controlAck", "command": "cancel"]
            case "disconnect":
                return ["event": "sourceState", "state": "disconnected"]
            default:
                return ["status": "ok"]
            }
        }

        func makeAutoReconnect() -> (NASSearchProvider) async -> Bool {
            { [weak self] provider in
                guard let self else { return false }
                if self.holdReconnect {
                    self.reconnectStarted = true
                    await withCheckedContinuation { (continue_: CheckedContinuation<Void, Never>) in
                        self.reconnectWaiter = continue_
                    }
                }
                do {
                    _ = try await provider.discover()
                    try await provider.login(account: "u", password: "p")
                    return try await provider.selectScopes(provider.config.scopes)
                } catch { return false }
            }
        }
        var reconnectHookStarted: Bool { reconnectStarted }
    }

    private var bridge: IsolationBridge!
    private var manager: NASConnectionManager!

    override func setUp() {
        super.setUp()
        bridge = IsolationBridge()
        manager = NASConnectionManager { _, _ in self.bridge }
        XCTAssertTrue(manager.ensureBridge(resourceDirectory: Self.makeResourceDirectory()))
    }

    private static func makeResourceDirectory() -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("ff2-disconnect-\(UUID().uuidString)")
        let bin = root.appendingPathComponent("MyNAS/bin", isDirectory: true)
        try? FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: bin.appendingPathComponent("mynas-core").path, contents: Data("fake".utf8))
        FileManager.default.createFile(atPath: root.appendingPathComponent("README-目录说明.md").path, contents: Data())
        return root
    }

    private func config(id: String, host: String) -> NASSourceConfig {
        NASSourceConfig(id: id, name: host, host: host, port: 5001, username: "u", scopes: ["/share"])
    }

    private func makeReadyPair() async throws -> (a: NASSearchProvider, b: NASSearchProvider,
                                                   configA: NASSourceConfig, configB: NASSourceConfig) {
        let configA = config(id: "AAAA", host: "a.example")
        let configB = config(id: "BBBB", host: "b.example")
        manager.rebuild(configs: [configA, configB], queryBudgetMs: 60_000, mountService: nil)
        let a = try XCTUnwrap(manager.provider(for: configA.id))
        let b = try XCTUnwrap(manager.provider(for: configB.id))
        let readyA = try await a.selectScopes(["/share"])
        XCTAssertTrue(readyA)
        let readyB = try await b.selectScopes(["/share"])
        XCTAssertTrue(readyB)
        XCTAssertTrue(a.ready, "夹具要求 A 已连接")
        XCTAssertTrue(b.ready, "夹具要求 B 已连接")
        a.autoReconnect = bridge.makeAutoReconnect()
        b.autoReconnect = bridge.makeAutoReconnect()
        return (a, b, configA, configB)
    }

    private func waitUntil(_ file: StaticString = #filePath, _ line: UInt = #line,
                           timeout: TimeInterval = 2,
                           _ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline {
                XCTFail("等待条件超时", file: file, line: line)
                return
            }
            await Task.yield()
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    func testDisconnectingOneSourceLeavesTheOtherConnectedAndSearching() async throws {
        let (a, b, configA, _) = try await makeReadyPair()
        let queryID = UUID()
        bridge.holdSearch("AAAA")
        bridge.holdSearch("BBBB")
        var eventsA: [ProviderEvent] = []
        let taskA = Task { await a.search("报告", queryID: queryID) { eventsA.append($0) } }
        var eventsB: [ProviderEvent] = []
        let taskB = Task { await b.search("报告", queryID: queryID) { eventsB.append($0) } }
        await waitUntil { self.bridge.hasCall("search", for: "AAAA") && self.bridge.hasCall("search", for: "BBBB") }

        await b.disconnect()

        bridge.releaseSearch("AAAA")
        bridge.releaseSearch("BBBB")
        await taskA.value
        await taskB.value

        XCTAssertFalse(bridge.hasCall("disconnect", for: "AAAA"), "断开 B 不得给 A 发 disconnect")
        XCTAssertFalse(bridge.hasCall("cancel", for: "AAAA"), "断开 B 不得取消 A 的活跃查询")
        XCTAssertFalse(bridge.hasCall("login", for: "AAAA"), "断开 B 不得触发 A 重新登录")
        XCTAssertEqual(bridge.calls("login", for: "AAAA").count, 0)

        XCTAssertTrue(manager.provider(for: configA.id) === a, "断开 B 不得替换 A 的 Provider 实例")
        XCTAssertTrue(a.ready, "断开 B 后 A 必须仍然已连接")
        XCTAssertEqual(bridge.processGeneration, 3, "共享核心进程不许因 B 断开重启")

        let aResults = eventsA.filter { !$0.results.isEmpty }
        XCTAssertFalse(aResults.isEmpty, "A 的搜索必须照常返回结果")
        XCTAssertEqual(eventsA.last?.state, .completed, "A 的搜索必须照常完成")

        XCTAssertFalse(b.ready)
        XCTAssertTrue(bridge.hasCall("disconnect", for: "BBBB"), "B 必须真的收到 disconnect")
    }

    func testLateResultsDoNotReviveDisconnectedSource() async throws {
        let (_, b, _, _) = try await makeReadyPair()
        let queryID = UUID()
        bridge.holdSearch("BBBB")
        var events: [ProviderEvent] = []
        let task = Task { await b.search("报告", queryID: queryID) { events.append($0) } }
        await waitUntil { self.bridge.hasCall("search", for: "BBBB") }

        await b.disconnect()
        bridge.releaseSearch("BBBB")
        await task.value

        XCTAssertFalse(b.ready, "断开后 B 不得变成在线")
        XCTAssertTrue(events.contains { $0.state == .searching },
                      "夹具要求断开前至少有过一次 searching 事件")
        let batches = events.filter { !$0.results.isEmpty }
        XCTAssertTrue(batches.isEmpty,
                      "断开之后不得再收到任何结果批次（收到 \(batches.count) 批）")
        let terminals = events.filter { !$0.isMetadataUpdate && $0.state != .searching }
        XCTAssertEqual(terminals.count, 1, "断开必须补发**恰好一次**终态，否则上层永久转圈")
        XCTAssertEqual(terminals.first?.state, .cancelled)
    }

    func testAutoReconnectDoesNotReviveDisconnectedSource() async throws {
        let (_, b, _, _) = try await makeReadyPair()

        bridge.bumpGeneration()
        XCTAssertTrue(b.needsReconnectAfterCoreRestart)

        bridge.holdReconnectHook()
        let queryID = UUID()
        var events: [ProviderEvent] = []
        let task = Task { await b.search("报告", queryID: queryID) { events.append($0) } }
        await waitUntil { self.bridge.reconnectHookStarted }

        await b.disconnect()
        let searchCallsBeforeRelease = bridge.calls("search", for: "BBBB").count
        bridge.releaseReconnectHook()
        await task.value

        XCTAssertFalse(b.ready, "断开后迟到的重连成功不许把 B 复活成在线")
        XCTAssertEqual(bridge.calls("search", for: "BBBB").count, searchCallsBeforeRelease,
                       "断开之后不许再把（旧）查询提交给设备")
        XCTAssertTrue(events.contains { $0.state == .failed },
                      "断开后的那次搜索必须如实结束，不许静默挂着")
    }

    func testRepeatedDisconnectIsIdempotentAndSourceCanBeReconnected() async throws {
        let (a, b, configA, configB) = try await makeReadyPair()

        await b.disconnect()
        await b.disconnect()
        await b.disconnect()

        XCTAssertTrue(manager.provider(for: configA.id) === a)
        XCTAssertTrue(a.ready, "重复断开 B 不得影响 A")

        XCTAssertEqual(b.config, configB, "断开不得改动 B 的已保存配置（含搜索位置）")

        let readyAgain = try await b.selectScopes(["/share"])
        XCTAssertTrue(readyAgain)
        XCTAssertTrue(b.ready, "重新连接后 B 必须恢复就绪")
        var events: [ProviderEvent] = []
        await b.search("报告", queryID: UUID()) { events.append($0) }
        XCTAssertEqual(events.last?.state, .completed, "重新连接后 B 的搜索必须可用")
        XCTAssertFalse(events.flatMap { $0.results }.isEmpty)
    }

    func testRebuildAfterDisconnectKeepsOtherSourceInstanceAndReady() async throws {
        let (a, b, configA, configB) = try await makeReadyPair()
        await b.disconnect()
        manager.rebuild(configs: [configA, configB], queryBudgetMs: 60_000, mountService: nil)
        XCTAssertTrue(manager.provider(for: configA.id) === a, "rebuild 不得替换 A 的实例")
        XCTAssertTrue(a.ready, "rebuild 不得把 A 踢下线")
        XCTAssertTrue(manager.provider(for: configB.id) === b, "断开的 B 配置仍在，rebuild 不得把它凭空换掉")
        XCTAssertFalse(b.ready)
        XCTAssertEqual(b.config, configB)
    }
}

@MainActor final class NASDisconnectAppWiringTests: XCTestCase {

    private func appModelCode() throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try AppModelSource.readRaw(callerFilePath: #filePath)

        return source.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
    }

    private func disconnectSourceBody() throws -> String {
        let code = try appModelCode()
        guard let range = code.range(of: "func disconnectSource(") else {
            XCTFail("AppModel 里找不到 disconnectSource")
            return ""
        }
        var index = range.lowerBound
        var depth = 0
        var started = false
        while index < code.endIndex {
            let character = code[index]
            if character == "{" { depth += 1; started = true }
            if character == "}" {
                depth -= 1
                if started && depth == 0 { break }
            }
            index = code.index(after: index)
        }
        return String(code[range.lowerBound..<index])
    }

    func testDisconnectSourceOnlyTouchesThatSource() throws {
        let body = try disconnectSourceBody()
        XCTAssertTrue(body.contains("disconnectOne"), "断开必须走管理器的单来源入口 disconnectOne")
        XCTAssertFalse(body.contains("rebuildNativeProviders"), "断开单台不得触发全局 rebuild")
        XCTAssertFalse(body.contains("changedQuery"), "断开单台不得重置整个搜索（会取消其它来源的在飞查询）")
        XCTAssertFalse(body.contains("nativeProviders.removeValue"), "断开不是移除：B 仍在表内，配置保留")
    }
}
