import XCTest
@testable import FlashFindCore

@MainActor
final class HistoryContextTests: XCTestCase {

    private let work = "src_nas_work"

    private final class Fake: SearchProvider, @unchecked Sendable {
        let source: SearchSource
        init(id: String) { source = SearchSource(id: id, name: id, type: .nas, displayName: id) }
        func search(_ text: String, queryID: UUID,
                    emit: @escaping @MainActor (ProviderEvent) -> Void) async {
            emit(ProviderEvent(queryID: queryID, sourceID: source.id, state: .completed))
        }
        func cancel(queryID: UUID) {}
    }

    func testTheRidesNextToArgsNotInsideThem() throws {
        let body = #"{"v":1,"id":"req-1","op":"locate","args":{"query":"预算"},"#
            + #""context":{"session_id":"sess-A","agent_id":"claude-code/1.0.31"}}"#
        let request = try AuthorityWire.decodeRequest(Data(body.utf8))

        XCTAssertEqual(request.context?.sessionID, "sess-A")
        XCTAssertEqual(request.context?.agentID, "claude-code/1.0.31")
        XCTAssertEqual(request.args.count, 1, "context 不该混进参数：\(request.args)")
        XCTAssertNil(request.args["session_id"])
        XCTAssertNil(request.args["agent_id"])
        XCTAssertNil(request.args["context"])
    }

    func testARequestWithoutContextIsNotAnError() throws {
        let line = Data(#"{"v":1,"id":"req-1","op":"locate","args":{"query":"预算"}}"#.utf8)
        let request = try AuthorityWire.decodeRequest(line)

        XCTAssertNil(request.context)
        XCTAssertEqual(request.operation, .locate)
    }

    func testBothLabelsSurviveTheRoundTrip() throws {
        let context = HistoryContext(sessionID: "sess-A", agentID: "claude-code/1.0.31")
        let request = AuthorityWire.request(tool: "locate",
                                             arguments: ToolArguments(["query": .string("预算")]),
                                             id: "req-1",
                                             context: context)
        let decoded = try AuthorityWire.decodeRequest(try AuthorityWire.line(request))

        XCTAssertEqual(decoded, request)
        XCTAssertEqual(decoded.context, context)
    }

    func testTheSessionIdIsStableWithinOneHelperProcess() {
        let source = HistoryContextSource()
        XCTAssertEqual(source.current().sessionID, source.current().sessionID)
        XCTAssertFalse(source.sessionID.isEmpty)
    }

    func testRestartingTheHelperYieldsADifferentSessionId() {
        XCTAssertNotEqual(HistoryContextSource().sessionID,
                          HistoryContextSource().sessionID)
    }

    func testTheSessionIdIsNeverTheRequestId() throws {
        let source = HistoryContextSource()
        let job = AuthorityJob(id: "req-42", op: .locate, arguments: [:],
                               history: source.current())
        XCTAssertNotEqual(job.history?.sessionID, job.id,
                          "session_id 不许拿 request id 顶替（§4.7 vs §6.4）")

        let text = try code(of: "Sources/FlashFindCore/MCP/HistoryContext.swift")
        for marker in ["MCPOwner", "AuthorityJob", "AuthorizationScope"] {
            XCTAssertFalse(text.contains(marker),
                           "HistoryContext.swift 不该引用「\(marker)」："
                           + "它只是标签，与判权无关（§7a）")
        }
    }

    func testTheAgentIdComesFromTheClientInfo() {
        let source = HistoryContextSource()
        source.noteClient(name: "claude-code", version: "1.0.31")
        XCTAssertEqual(source.current().agentID, "claude-code/1.0.31")
    }

    func testAClientWithoutANameIsUnknownWithALaunchStamp() {
        let source = HistoryContextSource(launchedAt: Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertEqual(source.current().agentID, "unknown/1800000000")

        source.noteClient(name: "   ", version: nil)
        XCTAssertEqual(source.current().agentID, "unknown/1800000000",
                       "空名字要按「没取到」处理")
    }

    func testAClientWithoutAVersionKeepsTheBareName() {
        let source = HistoryContextSource()
        source.noteClient(name: "cursor", version: "")
        XCTAssertEqual(source.current().agentID, "cursor")
    }

    func testNoPermissionOrRoutingFileMentionsTheHistoryContext() throws {
        let files = ["Sources/FlashFindCore/PermissionPolicy.swift",
                     "Sources/FlashFindCore/ToolRouter.swift",
                     "Sources/FlashFindCore/MCP/AuthorizedSourceSnapshot.swift"]

        for file in files {
            let text = try code(of: file)
            XCTAssertFalse(text.isEmpty, "没读到 \(file)，这条断言会假绿")
            XCTAssertFalse(text.contains("HistoryContext"),
                           "\(file) 里出现了 HistoryContext——"
                           + "它是不可信标签，绝不能进权限判定（§7a）")
        }
    }

    func testLongLabelsAreClampedBeforeTheyReachTheStore() throws {
        let long = String(repeating: "A", count: 10_000)
        let line = Data(
            (#"{"v":1,"id":"req-1","op":"locate","args":{},"context":{"session_id":""# + long +
             #"","agent_id":"x"}}"#).utf8)

        let context = try XCTUnwrap(AuthorityWire.decodeRequest(line).context)
        XCTAssertEqual(context.sessionID.count, HistoryContext.maxLabelLength,
                       "不可信标签必须有界（§7a）")
        XCTAssertEqual(context.agentID, "x")
    }

    func testLabelsNeverCarryControlCharacters() {
        let dirty = HistoryContext(sessionID: "abc\ndef\u{0000}ghi", agentID: "x\r\ty")
        let clean = dirty.clamped

        XCTAssertFalse(clean.sessionID.unicodeScalars.contains
                        { CharacterSet.controlCharacters.contains($0) },
                       "标签不许带控制字符：\(clean.sessionID.unicodeScalars.map { $0 })")
        XCTAssertFalse(clean.agentID.unicodeScalars.contains
                        { CharacterSet.controlCharacters.contains($0) })
        XCTAssertEqual(clean.sessionID, "abc def ghi")
        XCTAssertEqual(clean.agentID, "x y")
    }

    func testALabelOfOnlyNoiseFallsBackToUnknown() throws {
        let line = Data(
            #"{"v":1,"id":"req-1","op":"locate","args":{},"context":{"session_id":" \n\t","agent_id":"z"}}"#
                .utf8)
        let context = try XCTUnwrap(AuthorityWire.decodeRequest(line).context)
        XCTAssertEqual(context.sessionID, "unknown")
    }

    func testTheContextCarriesExactlyTwoKeys() throws {
        let text = try code(of: "Sources/FlashFindCore/MCP/HistoryContext.swift")

        guard let block = text.range(of: "enum CodingKeys: String, CodingKey {") else {
            return XCTFail("HistoryContext 里找不到 CodingKeys，这条断言会假绿")
        }
        let rest = text[block.upperBound...]
        guard let closing = rest.firstIndex(of: "}") else {
            return XCTFail("CodingKeys 没有闭合，这条断言会假绿")
        }
        let body = String(rest[rest.startIndex..<closing])
        let keys = body.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("case ") }

        XCTAssertEqual(Set(keys), ["case sessionID = \"session_id\"",
                                   "case agentID = \"agent_id\""],
                       "context 的键闭集变了：\(keys)")
    }

    func testTheContextTypeMentionsNoPathQueryOrCredential() throws {
        let text = try code(of: "Sources/FlashFindCore/MCP/HistoryContext.swift")
        for marker in ["absolutePath", "query", "prompt", "password", "Keychain", "Credential"] {
            XCTAssertFalse(text.contains(marker),
                           "HistoryContext.swift 里出现了「\(marker)」——"
                           + "History 只存 source_id + 相对路径 + 标签（§6.3）")
        }
    }

    @MainActor
    func testDifferentLabelsDoNotChangeTheAnswer() async throws {
        let settings = AIAccessSettings(isEnabled: true, allowedSources: [work])
        let provider = Fake(id: work)

        func answer(label: HistoryContext?) async -> ToolOutcome {
            let service = RoutingAuthorityService(
                settings: { settings },
                sources: {
                    let scheduler = await SearchScheduler(providers: [provider])
                    return [AuthoritySource(id: self.work, name: "Work NAS",
                                            execution: SourceExecutionHandle(
                                                provider: provider, scheduler: scheduler))]
                },
                referenceStore: nil)
            return await service.handle(AuthorityJob(id: "req-1", op: .locate,
                                                     arguments: ["query": .string("预算")],
                                                     history: label))
        }

        let plain = await answer(label: nil)
        let honest = await answer(label: HistoryContext(sessionID: "sess-A", agentID: "claude-code/1.0.31"))
        let forged = await answer(label: HistoryContext(
            sessionID: String(repeating: "x", count: 5_000),
            agentID: "admin\n\u{0000}root"))

        XCTAssertEqual(plain, honest, "换个诚实标签不该有任何差别")
        XCTAssertEqual(plain, forged, "伪造标签也绝不能改变判定结果（§7a）")
    }

    private func code(of relativePath: String) throws -> String {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(relativePath)
        let source = try String(contentsOf: url, encoding: .utf8)
        return source.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
    }
}
