import XCTest
@testable import FlashFindCore

final class AuthorityWireTests: XCTestCase {


    func testOperationIsTheToolName() {
        for schema in ToolCatalog.all {
            let wire = AuthorityWire.request(tool: schema.name, arguments: ToolArguments())
            XCTAssertEqual(wire.op, schema.name)
            XCTAssertEqual(wire.operation?.rawValue, schema.name,
                           "\(schema.name) 的 op 在 Operation 里找不到同名项")
        }
    }

    func testPingIsNotATool() {
        XCTAssertFalse(ToolCatalog.all.contains { $0.name == AuthorityWire.Operation.ping.rawValue },
                       "ping 是传输层探活，不是 Tool")
        XCTAssertEqual(ToolCatalog.all.count, 6)
    }


    func testArgumentMappingSurvivesTheWireRoundTrip() {
        let cases: [(title: String, argument: ToolArgument, expected: ToolArgument)] = [
            ("字符串", .string("年度报告"), .string("年度报告")),
            ("空串", .string(""), .string("")),
            ("整数", .integer(7), .integer(7)),
            ("负数", .integer(-3), .integer(-3)),
            ("字符串数组", .stringArray(["a", "b"]), .stringArray(["a", "b"])),
            ("空数组", .stringArray([]), .stringArray([])),
            ("bool", .unsupported, .unsupported),
            ("小数", .unsupported, .unsupported),
            ("null", .unsupported, .unsupported),
            ("对象", .unsupported, .unsupported),
            ("混合数组", .unsupported, .unsupported),
        ]

        for item in cases {
            let wire = AuthorityWire.arguments(from: ["p": item.argument])
            let back = AuthorityWire.toolArguments(from: wire)
            XCTAssertEqual(back["p"], item.expected, "\(item.title)：往返之后变了")
        }
    }

    func testArgumentKeysPassThroughUnchanged() {
        let arguments = ToolArguments(["query": .string("q"),
                                       "per_query_limit": .integer(3),
                                       "modified_after": .string("2026-10-01T00:00:00+08:00"),
                                       "source_ids": .stringArray(["src_a"]),
                                       "未在 schema 里出现过的键": .integer(1)])
        let wire = AuthorityWire.request(tool: "locate", arguments: arguments, id: "r1")

        XCTAssertEqual(Set(wire.args.keys), Set(arguments.values.keys),
                       "线上键必须与入参键完全一致（改名是「同一事实写两遍」的开端）")
        XCTAssertEqual(AuthorityWire.toolArguments(from: wire.args), arguments)
    }

    func testEveryToolArgumentShapeRoundTrips() {
        for schema in ToolCatalog.all {
            var arguments: [String: ToolArgument] = [:]
            for parameter in schema.parameters {
                switch parameter.kind {
                case .string:      arguments[parameter.name] = .string("x")
                case .integer:     arguments[parameter.name] = .integer(2)
                case .stringArray: arguments[parameter.name] = .stringArray(["src_a"])
                }
            }
            let wire = AuthorityWire.request(tool: schema.name, arguments: ToolArguments(arguments))
            XCTAssertEqual(AuthorityWire.toolArguments(from: wire.args), ToolArguments(arguments),
                           "\(schema.name) 的参数过一趟线就变形了")
            XCTAssertEqual(Set(wire.args.keys), Set(arguments.keys),
                           "\(schema.name) 的线上键与 schema 参数不一致")
        }
    }

    func testSourceIDsOnTheWireIsTheAgentsRequestNotAnAuthorization() throws {
        let wire = AuthorityWire.request(tool: "locate",
                                         arguments: ToolArguments(["query": .string("q"),
                                                                   "source_ids": .stringArray(["src_a"])]))
        XCTAssertEqual(wire.args["source_ids"], .array([.string("src_a")]),
                       "Agent 点名的来源必须原样到达权威端")

        let plain = AuthorityWire.request(tool: "locate", arguments: ToolArguments(["query": .string("q")]))
        XCTAssertNil(plain.args["source_ids"])
    }


    func testValueRoundTripsEveryJSONShape() throws {
        let values: [AuthorityWire.Value] = [
            .string("中文 / 带斜杠 / \"引号\""),
            .int(-3),
            .double(1.5),
            .bool(true),
            .null,
            .array([.string("a"), .int(2)]),
            .object(["k": .array([.bool(false)]), "n": .null]),
        ]
        for value in values {
            let data = try JSONEncoder().encode(value)
            let decoded = try JSONDecoder().decode(AuthorityWire.Value.self, from: data)
            XCTAssertEqual(decoded, value)
        }
    }

    func testIntegersStayIntegers() throws {
        let decoded = try JSONDecoder().decode(AuthorityWire.Value.self, from: Data("5".utf8))
        XCTAssertEqual(decoded, .int(5))
    }

    func testRequestAndResponseRoundTrip() throws {
        let request = AuthorityWire.request(tool: "search",
                                            arguments: ToolArguments(["query": .string("q"),
                                                                      "limit": .integer(10)]),
                                            id: "req-1")
        let decoded = try AuthorityWire.decodeRequest(try AuthorityWire.line(request))
        XCTAssertEqual(decoded.id, "req-1")
        XCTAssertEqual(decoded.op, "search")
        XCTAssertEqual(decoded.args["query"], .string("q"))
        XCTAssertEqual(decoded.args["limit"], .int(10))

        let response = AuthorityWire.Response(id: "req-1", ok: false,
                                              error: .init(code: "auth_required", message: "m"))
        let decodedResponse = try AuthorityWire.decodeResponse(try AuthorityWire.line(response))
        XCTAssertEqual(decodedResponse.error?.code, "auth_required")
        XCTAssertNil(decodedResponse.result)
    }

    func testPongCarriesNothingButLiveness() {
        let response = AuthorityWire.pong(id: "p")
        guard case .object(let fields)? = response.result else {
            return XCTFail("pong 的结果不是对象：\(String(describing: response.result))")
        }
        XCTAssertEqual(Set(fields.keys), ["pong"])
        XCTAssertTrue(AuthorityWire.isPong(response))
        XCTAssertFalse(AuthorityWire.isPong(AuthorityWire.Response(id: "p", ok: true)))
    }

    func testMissingResultIsNotASuccess() {
        let outcome = UnixSocketAuthorityLink.outcome(.success(AuthorityWire.Response(id: "x", ok: true)))
        guard case .failure(let code, _) = outcome else {
            return XCTFail("没有正文却算成功了：\(outcome)")
        }
        XCTAssertEqual(code, "internal_error")
    }

    func testAuthorityFailureCodeIsForwardedVerbatim() {
        let response = AuthorityWire.Response(id: "x", ok: false,
                                              error: .init(code: "source_unavailable", message: "m"))
        XCTAssertEqual(UnixSocketAuthorityLink.outcome(.success(response)),
                       .failure(code: "source_unavailable", message: "m"))
    }


    func testStandardPathIsUnderApplicationSupport() {
        let home = URL(fileURLWithPath: "/Users/someone")
        XCTAssertEqual(AuthoritySocketPath.standard(home: home),
                       "/Users/someone/Library/Application Support/FlashFind2/ipc/mcp.sock")
        XCTAssertEqual(AuthoritySocketPath.directory(of: "/tmp/a/mcp.sock"), "/tmp/a")
    }
}
