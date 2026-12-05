import XCTest
import MCP
@testable import FlashFindCore

final class MCPHandlerTests: XCTestCase {

    private final class RecordingLink: AuthorityLink, @unchecked Sendable {

        struct Call: Equatable {
            let tool: String
            let arguments: ToolArguments

            let context: HistoryContext?
        }

        private let lock = NSLock()
        private var recorded: [Call] = []
        private var outcome: ToolOutcome

        init(outcome: ToolOutcome = .success(json: #"{"ok":true,"results":[]}"#)) {
            self.outcome = outcome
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

    private let mac = "local_mac"
    private let nas = "src_nas_work"

    private func handler(link: AuthorityLink) -> MCPHandler {
        MCPHandler(link: link)
    }

    func testToolsListIsExactlyTheCatalog() {
        let handler = handler(link: RecordingLink())
        let result = handler.listTools()

        XCTAssertEqual(ToolCatalog.all.count, 6, "六个 Tool 是 §4.3 的契约，数量变了就要改方案")
        XCTAssertEqual(result.tools.map(\.name), ToolCatalog.all.map(\.name),
                       "tools/list 的顺序就是 ToolCatalog 的顺序（客户端会缓存它）")
        XCTAssertNil(result.nextCursor, "六个 Tool 一次给完，不分页")
    }

    func testEveryCatalogParameterIsCarriedIntoTheSchema() throws {
        let tools = MCPHandler.tools
        XCTAssertEqual(tools.count, ToolCatalog.all.count)

        for (tool, schema) in zip(tools, ToolCatalog.all) {
            XCTAssertEqual(tool.name, schema.name)

            let input = try XCTUnwrap(tool.inputSchema.objectValue, "\(schema.name) 的 inputSchema 不是对象")
            XCTAssertEqual(input["type"]?.stringValue, "object")
            XCTAssertEqual(input["additionalProperties"]?.boolValue, false,
                           "权威端拒收未声明参数，schema 要如实写出来")
            XCTAssertEqual(input["required"]?.arrayValue?.compactMap(\.stringValue),
                           schema.requiredNames,
                           "\(schema.name) 的必填集合与声明不一致")

            let properties = try XCTUnwrap(input["properties"]?.objectValue)
            XCTAssertEqual(Set(properties.keys), Set(schema.parameters.map(\.name)),
                           "\(schema.name) 的参数集合与声明不一致")

            for parameter in schema.parameters {
                let json = try XCTUnwrap(properties[parameter.name]?.objectValue,
                                         "\(schema.name).\(parameter.name) 没有 properties 片段")
                XCTAssertEqual(json["description"]?.stringValue, parameter.summary,
                               "\(schema.name).\(parameter.name) 的说明与声明不一致")

                switch parameter.kind {
                case .string:
                    XCTAssertEqual(json["type"]?.stringValue, "string")
                    XCTAssertEqual(json["enum"]?.arrayValue?.compactMap(\.stringValue),
                                   parameter.allowedValues,
                                   "\(schema.name).\(parameter.name) 的闭集没有翻译")
                case .integer:
                    XCTAssertEqual(json["type"]?.stringValue, "integer")
                    XCTAssertEqual(json["minimum"]?.intValue, parameter.minimum)
                    XCTAssertEqual(json["maximum"]?.intValue, parameter.maximum,
                                   "\(schema.name).\(parameter.name) 的上限没有翻译")
                    XCTAssertEqual(json["default"]?.intValue, integer(parameter.defaultValue))
                case .stringArray:
                    XCTAssertEqual(json["type"]?.stringValue, "array")
                    XCTAssertEqual(json["items"]?.objectValue?["type"]?.stringValue, "string")
                    XCTAssertEqual(json["minItems"]?.intValue, parameter.minItems)
                    XCTAssertEqual(json["maxItems"]?.intValue, parameter.maxItems)
                }
            }
        }
    }

    func testToolDescriptionIsTheCatalogSummary() {
        for (tool, schema) in zip(MCPHandler.tools, ToolCatalog.all) {
            XCTAssertEqual(tool.description, schema.summary,
                           "\(schema.name) 的 description 必须就是 schema 里那句，不许另写一份")
        }
    }

    func testCallToolForwardsTheToolNameAndRawArguments() async throws {
        let link = RecordingLink()
        let result = await handler(link: link).callTool(
            .init(name: "locate",
                  arguments: ["query": .string("  年度报告  "),
                              "source_ids": .array([.string(nas)]),
                              "kind": .string("folder"),
                              "limit": .int(9)]))

        XCTAssertEqual(result.isError, false)
        XCTAssertEqual(link.calls.count, 1)
        let call = try XCTUnwrap(link.calls.first)
        XCTAssertEqual(call.tool, "locate")
        XCTAssertEqual(call.arguments, ["query": .string("  年度报告  "),
                                        "source_ids": .stringArray([nas]),
                                        "kind": .string("folder"),
                                        "limit": .integer(9)],
                       "参数必须原样：trim / 钳位 / 补默认值都是 App 的事")
    }

    func testUnknownToolIsForwardedInsteadOfJudgedHere() async throws {
        let link = RecordingLink(outcome: .failure(code: "unknown_tool",
                                                   message: "Unknown tool 'delete_everything'."))
        let result = await handler(link: link).callTool(.init(name: "delete_everything"))

        XCTAssertEqual(try XCTUnwrap(link.calls.first).tool, "delete_everything",
                       "handler 不该在这里拦未知工具")
        XCTAssertEqual(result.isError, true)
        XCTAssertEqual(try failureBody(of: result)["code"] as? String, "unknown_tool")
    }

    func testUnsupportedJSONTypesSurviveAsUnsupported() async throws {
        let cases: [(title: String, arguments: [String: Value])] = [
            ("bool 当 string", ["kind": .bool(true)]),
            ("小数当整数", ["limit": .double(1.5)]),
            ("数组里混了数字", ["source_ids": .array([.string("a"), .int(1)])]),
            ("对象当 query", ["query": .object([:])]),
            ("null 当时间戳", ["modified_after": .null]),
        ]

        for item in cases {
            let link = RecordingLink()
            _ = await handler(link: link).callTool(.init(name: "locate", arguments: item.arguments))

            let call = try XCTUnwrap(link.calls.first, "\(item.title)：请求根本没送出去")
            XCTAssertEqual(Set(call.arguments.values.keys), Set(item.arguments.keys),
                           "\(item.title)：键被丢了，权限会因此放宽")
            XCTAssertTrue(call.arguments.values.values.allSatisfy { $0 == .unsupported },
                          "\(item.title)：认不出的类型必须保留成 .unsupported，"
                          + "实际是 \(call.arguments.values)")
        }
    }

    func testSuccessPayloadIsReturnedVerbatim() async throws {
        let link = RecordingLink(outcome: .success(json: #"{"ok":true,"results":["a"]}"#))
        let result = await handler(link: link).callTool(
            .init(name: "search", arguments: ["query": .string("报告")]))

        XCTAssertEqual(result.isError, false)
        XCTAssertEqual(try text(of: result), #"{"ok":true,"results":["a"]}"#,
                       "适配层不许改写结果正文")
        XCTAssertEqual(result.content.count, 1)
    }

    func testLinkFailureCodeIsForwardedUnchanged() async throws {
        let link = RecordingLink(outcome: .failure(code: "source_unavailable",
                                                   message: "The source is offline right now."))
        let result = await handler(link: link).callTool(
            .init(name: "search", arguments: ["query": .string("报告")]))

        XCTAssertEqual(result.isError, true)
        let body = try failureBody(of: result)
        XCTAssertEqual(body["code"] as? String, "source_unavailable",
                       "执行端的码必须原样转发：改码等于把 §4.2 的语义销毁在适配层")
        XCTAssertEqual(body["message"] as? String, "The source is offline right now.")
        XCTAssertEqual(body["ok"] as? Bool, false)
    }

    func testFailureIsNotAProtocolError() async throws {
        let link = RecordingLink(outcome: .failure(code: "invalid_argument", message: "query must be a string."))
        let result = await handler(link: link).callTool(.init(name: "locate"))

        let body = try text(of: result)
        XCTAssertEqual(try failureBody(of: result)["code"] as? String, "invalid_argument")
        for protocolCode in ["-32601", "-32602", "-32603"] {
            XCTAssertFalse(body.contains(protocolCode), "Tool Error 正文里不许出现 JSON-RPC 错误号")
        }
    }

    func testServerIdentityIsMachineReadable() {
        XCTAssertEqual(MCPHandler.serverName, "flashfind")
        XCTAssertFalse(MCPHandler.serverName.isEmpty)
        XCTAssertTrue(MCPHandler.serverName.allSatisfy(\.isASCII))

        XCTAssertEqual(MCPHandler.serverVersion, AppVersion.machineReadable,
                       "版本号的唯一出处是 AppVersion，别处不许再读一次 Info.plist")
        XCTAssertFalse(MCPHandler.serverVersion.isEmpty)
        XCTAssertTrue(MCPHandler.serverVersion.allSatisfy(\.isASCII),
                      "serverInfo.version 出现非 ASCII，说明有人换成了界面文案")

        XCTAssertTrue(MCPHandler.instructions.contains("list_sources"),
                      "instructions 的唯一作用是告诉模型先调 list_sources")
    }

    func testUnreachableLinkNeverPretendsToSucceed() async {
        let path = "/tmp/flashfind-no-such-app-\(UUID().uuidString.prefix(8))/mcp.sock"
        let outcome = await UnixSocketAuthorityLink(path: path)
            .call(tool: "list_sources", arguments: ToolArguments())

        guard case .failure(let code, let message) = outcome else {
            return XCTFail("连不上执行端却返回了成功：\(outcome)")
        }
        XCTAssertEqual(code, "flashfind_app_unavailable")
        XCTAssertFalse(message.isEmpty)
        XCTAssertFalse(message.contains("/"), "文案里不许带路径")
    }

    private func integer(_ value: ToolDefault?) -> Int? {
        if case .integer(let number)? = value { return number }
        return nil
    }

    private func text(of result: CallTool.Result) throws -> String {
        let first = try XCTUnwrap(result.content.first)
        guard case .text(let text, _, _) = first else {

            XCTFail("结果不是文本内容：\(first)")
            throw NotText()
        }
        return text
    }

    private struct NotText: Error {}

    private func failureBody(of result: CallTool.Result) throws -> [String: Any] {
        let raw = try text(of: result)
        let parsed = try JSONSerialization.jsonObject(with: Data(raw.utf8))
        return try XCTUnwrap(parsed as? [String: Any], "失败正文不是 JSON 对象：\(raw)")
    }
}
