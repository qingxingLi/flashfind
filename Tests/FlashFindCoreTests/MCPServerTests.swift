import XCTest
import MCP
@testable import FlashFindCore

final class MCPServerTests: XCTestCase {

    private final class RecordingLink: AuthorityLink, @unchecked Sendable {

        struct Call: Equatable {
            let tool: String
            let arguments: ToolArguments
            let context: HistoryContext?
        }

        private let lock = NSLock()
        private var recorded: [Call] = []
        var outcome: ToolOutcome = .success(json: #"{"ok":true,"results":[]}"#)

        init(outcome: ToolOutcome? = nil) {
            if let outcome { self.outcome = outcome }
        }

        func call(tool: String, arguments: ToolArguments, context: HistoryContext?) async -> ToolOutcome {
            lock.withLock { recorded.append(Call(tool: tool, arguments: arguments, context: context)) }
            return lock.withLock { outcome }
        }

        var calls: [Call] {
            lock.lock()
            defer { lock.unlock() }
            return recorded
        }
    }

    private func makeServer() -> Server {
        Server(name: MCPHandler.serverName,
               version: MCPHandler.serverVersion,
               instructions: MCPHandler.instructions,
               capabilities: .init(tools: .init(listChanged: false)))
    }

    private func connect(link: any AuthorityLink) async throws
        -> (server: Server, client: Client, initialized: Initialize.Result) {

        let handler = MCPHandler(link: link)
        let server = makeServer()
        await server.withMethodHandler(ListTools.self) { _ in handler.listTools() }
        await server.withMethodHandler(CallTool.self) { parameters in
            await handler.callTool(parameters)
        }

        let (clientTransport, serverTransport) = await InMemoryTransport.createConnectedPair()
        try await server.start(transport: serverTransport)

        let client = Client(name: "flashfind-tests", version: "0.0.0")
        let initialized = try await client.connect(transport: clientTransport)
        return (server, client, initialized)
    }


    func testInitializeCompletesAndAdvertisesTools() async throws {
        let wired = try await connect(link: RecordingLink())

        XCTAssertTrue(Version.supported.contains(wired.initialized.protocolVersion),
                      "握手回来的版本不在 SDK 的支持集合里：\(wired.initialized.protocolVersion)")
        XCTAssertEqual(wired.initialized.serverInfo.name, MCPHandler.serverName)
        XCTAssertEqual(wired.initialized.serverInfo.version, MCPHandler.serverVersion)
        XCTAssertEqual(wired.initialized.instructions, MCPHandler.instructions)
        XCTAssertNotNil(wired.initialized.capabilities.tools,
                        "没声明 tools 能力，客户端不会显示任何 Tool")
        XCTAssertEqual(wired.initialized.capabilities.tools?.listChanged, false,
                       "声明了 listChanged 却不发通知，客户端会一直等")

        await wired.client.disconnect()
        await wired.server.stop()
    }

    func testUnknownProtocolVersionFallsBackToTheSDKsLatest() async throws {
        let (clientTransport, serverTransport) = await InMemoryTransport.createConnectedPair()
        let server = makeServer()
        try await server.start(transport: serverTransport)
        try await clientTransport.connect()

        let incoming = await clientTransport.receive()
        let request = #"""
        {"jsonrpc":"2.0","id":7,"method":"initialize","params":{"protocolVersion":"1999-01-01","capabilities":{},"clientInfo":{"name":"raw","version":"0"}}}
        """#
        try await clientTransport.send(Data(request.utf8))

        let data = try await firstMessage(of: incoming)
        let message = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])

        XCTAssertEqual(message["jsonrpc"] as? String, "2.0", "线路上每一行都必须是 JSON-RPC 2.0")
        XCTAssertEqual(message["id"] as? Int, 7, "响应必须带回同一个 id")
        let result = try XCTUnwrap(message["result"] as? [String: Any])
        XCTAssertEqual(result["protocolVersion"] as? String, Version.latest,
                       "不认识的版本要回落到 SDK 的最新版本")

        await server.stop()
    }


    func testToolsListOverTheWireMatchesTheCatalog() async throws {
        let wired = try await connect(link: RecordingLink())
        let listed = try await wired.client.listTools()

        XCTAssertEqual(listed.tools.map(\.name), ToolCatalog.all.map(\.name))
        XCTAssertNil(listed.nextCursor)

        await wired.client.disconnect()
        await wired.server.stop()
    }

    func testToolCallOverTheWireReachesTheLink() async throws {
        let link = RecordingLink()
        let wired = try await connect(link: link)

        let called = try await wired.client.callTool(
            name: "search",
            arguments: ["query": .string("年度报告"), "limit": .int(7)])

        XCTAssertEqual(called.isError, false)
        XCTAssertEqual(called.content.count, 1)
        guard case .text(let body, _, _) = try XCTUnwrap(called.content.first) else {
            return XCTFail("结果不是文本内容")
        }
        XCTAssertEqual(body, #"{"ok":true,"results":[]}"#, "适配层不许改写执行端给的结果")

        let call = try XCTUnwrap(link.calls.first)
        XCTAssertEqual(call.tool, "search")
        XCTAssertEqual(call.arguments, ["query": .string("年度报告"), "limit": .integer(7)])

        await wired.client.disconnect()
        await wired.server.stop()
    }

    func testRejectedCallComesBackAsAToolErrorOverTheWire() async throws {
        let wired = try await connect(link: RecordingLink(
            outcome: .failure(code: "unknown_tool",
                              message: "Unknown tool 'no_such_tool'. Call tools/list to see the available tools.")))

        let called = try await wired.client.callTool(name: "no_such_tool")
        XCTAssertEqual(called.isError, true)
        guard case .text(let body, _, _) = try XCTUnwrap(called.content.first) else {
            return XCTFail("结果不是文本内容")
        }
        let parsed = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any])
        XCTAssertEqual(parsed["code"] as? String, "unknown_tool")

        await wired.client.disconnect()
        await wired.server.stop()
    }


    private struct WireTimeout: Error {}

    private func firstMessage(of stream: AsyncThrowingStream<Data, Error>) async throws -> Data {
        try await withThrowingTaskGroup(of: Data.self) { group in
            group.addTask {
                for try await message in stream { return message }
                throw WireTimeout()
            }
            group.addTask {
                try await Task.sleep(nanoseconds: 10 * 1_000_000_000)
                throw WireTimeout()
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw WireTimeout() }
            return first
        }
    }
}
