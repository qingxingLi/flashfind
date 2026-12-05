import XCTest
@testable import FlashFindCore

@MainActor
final class NASSourceSlotReleaseTests: XCTestCase {


    private final class Bridge: MyNASBridgeTransport {
        var files: [[String: Any]] = []
        var gate: Gate?
        var searchCount = 0

        func request(_ command: String, sourceID: String, queryID: String,
                     fields: [String: Any],
                     event: (([String: Any]) -> Void)?) async throws -> [String: Any] {
            switch command {
            case "discover":
                return ["event": "capabilities"]
            case "login":
                return ["event": "authState", "state": "scopeReady"]
            case "search":
                searchCount += 1
                if let gate { await gate.wait() }
                event?(["event": "batch", "sourceID": sourceID, "queryID": queryID, "files": files])
                return ["resultState": "completed", "isComplete": true]
            default:
                return ["event": "controlAck"]
            }
        }
    }

    private final class Gate {
        private(set) var arrived = false
        var open = false

        func wait() async {
            arrived = true
            for _ in 0..<20_000 {
                if open { return }
                await Task.yield()
            }
        }
    }

    private final class Sink {
        var events: [ProviderEvent] = []
        var messages: [String] { events.compactMap(\.message) }
        var last: ProviderEvent? { events.last }
    }

    private func makeProvider(_ bridge: Bridge) async throws -> NASSearchProvider {
        let config = NASSourceConfig(id: "nas-slot", name: "NAS 槽位", vendor: .synology,
                                     host: "192.168.1.96", port: 5001, username: "u",
                                     scope: "/示例共享")
        let provider = NASSearchProvider(bridge: bridge, config: config, port: 5001)
        _ = try await provider.discover()
        try await provider.login(account: "u", password: "p")
        XCTAssertTrue(provider.ready, "装配完必须就绪，否则后面的失败与占用无关")
        return provider
    }


    func testAnotherOwnerCanSearchAfterTheQueryCompleted() async throws {
        let provider = try await makeProvider(Bridge())

        let first = UUID()
        let firstSink = Sink()
        await provider.search("投诉台账", queryID: first, owner: .ui) { firstSink.events.append($0) }
        XCTAssertEqual(firstSink.last?.state, .completed, "第一次搜索本身要先正常结束")

        let second = UUID()
        let secondSink = Sink()
        await provider.search("投诉台账", queryID: second, owner: .mcp(sessionID: "s-1")) {
            secondSink.events.append($0)
        }

        XCTAssertEqual(secondSink.last?.state, .completed,
                       "换调用方后被挡了：\(secondSink.messages)")
        XCTAssertFalse(secondSink.messages.contains { $0.contains("另一个调用方") },
                       "结束后不该再报占用：\(secondSink.messages)")
    }

    func testTheUICanSearchAfterAnMCPQueryCompleted() async throws {
        let provider = try await makeProvider(Bridge())

        let agentQuery = UUID()
        let agentSink = Sink()
        await provider.search("投诉台账", queryID: agentQuery, owner: .mcp(sessionID: "s-2")) {
            agentSink.events.append($0)
        }
        XCTAssertEqual(agentSink.last?.state, .completed)

        let uiQuery = UUID()
        let uiSink = Sink()
        await provider.search("投诉台账", queryID: uiQuery, owner: .ui) { uiSink.events.append($0) }

        XCTAssertEqual(uiSink.last?.state, .completed, "GUI 被 MCP 的残留占用挡住了：\(uiSink.messages)")
    }

    func testAnotherOwnerIsStillRejectedWhileTheQueryIsReallyRunning() async throws {
        let bridge = Bridge()
        let gate = Gate()
        bridge.gate = gate
        let provider = try await makeProvider(bridge)

        let first = UUID()
        let firstSink = Sink()
        let running = Task { await provider.search("第一轮", queryID: first, owner: .ui) {
            firstSink.events.append($0)
        } }
        for _ in 0..<2_000 where !gate.arrived { await Task.yield() }
        XCTAssertTrue(gate.arrived, "桥没有停在 search 里，测试前提不成立")

        let second = UUID()
        let secondSink = Sink()
        await provider.search("第二轮", queryID: second, owner: .mcp(sessionID: "s-3")) {
            secondSink.events.append($0)
        }
        XCTAssertEqual(secondSink.last?.state, .failed, "真的在跑时必须拒绝，不能放两个任务进设备")
        XCTAssertTrue(secondSink.messages.contains { $0.contains("另一个调用方") },
                      "拒绝的理由要说得出来：\(secondSink.messages)")

        gate.open = true
        await running.value
        XCTAssertEqual(firstSink.last?.state, .completed, "被保护的那一次要正常跑完")
    }

    func testLateMetadataIsStillAcceptedForTheQueryThatJustFinished() async throws {
        let provider = try await makeProvider(Bridge())

        let first = UUID()
        await provider.search("投诉台账", queryID: first, owner: .ui) { _ in }
        XCTAssertTrue(provider.acceptsLateMetadata(for: first),
                      "刚结束的那次，迟到补发必须还放行")
        XCTAssertFalse(provider.acceptsLateMetadata(for: UUID()),
                       "从没跑过的查询不该被放行")
    }

    func testTheLateMetadataWindowClosesWhenANewQueryStarts() async throws {
        let provider = try await makeProvider(Bridge())

        let first = UUID()
        await provider.search("第一轮", queryID: first, owner: .ui) { _ in }
        XCTAssertTrue(provider.acceptsLateMetadata(for: first))

        let second = UUID()
        await provider.search("第二轮", queryID: second, owner: .ui) { _ in }
        XCTAssertFalse(provider.acceptsLateMetadata(for: first),
                       "新查询一开始，上一次的补发窗口必须关掉")
        XCTAssertTrue(provider.acceptsLateMetadata(for: second))
    }
}
