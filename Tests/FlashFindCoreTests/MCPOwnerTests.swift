import XCTest
@testable import FlashFindCore

final class MCPOwnerTests: XCTestCase {

    func testEachWireRequestBecomesItsOwnOwner() {
        let a = MCPOwner.owner(requestID: "9F1E6C1A-0000-4000-8000-000000000001")
        let b = MCPOwner.owner(requestID: "9F1E6C1A-0000-4000-8000-000000000002")

        XCTAssertNotEqual(a, b, "两条请求变成同一个 owner 就会互相取消")
        if case .mcp(let sessionID) = a {
            XCTAssertEqual(sessionID, "9F1E6C1A-0000-4000-8000-000000000001",
                           "能原样保留就原样保留：诊断时 `mcp:<id>` 要能和日志对得上")
        } else {
            XCTFail("请求必须映射成 .mcp，不能是 .ui")
        }
    }

    func testOneWireRequestIsOneOwnerAcrossItsSubQueries() {
        let requestID = "8C0A0B7E-1111-4000-8000-00000000ABCD"
        let owners = (0..<5).map { _ in MCPOwner.owner(requestID: requestID) }
        XCTAssertEqual(Set(owners).count, 1, "同一条请求的子查询必须同 owner")
    }

    func testTheMCPOwnerIsNeverTheUIOwner() {
        let owner = MCPOwner.owner(requestID: "abc")
        XCTAssertFalse(owner.isUserInteractive, "MCP owner 不许是 .ui")
        XCTAssertEqual(SearchOwner.ui.isUserInteractive, true)
    }

    func testTheOwnerLabelIsDiagnosticAndPrefixed() {
        XCTAssertEqual(MCPOwner.owner(requestID: "req-1").label, "mcp:req-1")
        XCTAssertEqual(SearchOwner.ui.label, "ui")
    }

    func testAnOverlongOrHostileIDIsBounded() {
        let hostile = String(repeating: "A", count: 4_000)
        let sessionID = MCPOwner.sessionID(for: hostile)

        XCTAssertLessThanOrEqual(sessionID.utf8.count, MCPOwner.maxDigestSessionIDBytes,
                                 "超长 id 直接把调度器的键和日志撑爆")
        XCTAssertFalse(sessionID.contains("A"), "不可用的 id 不该原样出现在标签里")

        let withNewline = MCPOwner.sessionID(for: "req\n1")
        XCTAssertFalse(withNewline.contains("\n"), "控制字符能伪造日志行")
        XCTAssertLessThanOrEqual(withNewline.utf8.count, MCPOwner.maxDigestSessionIDBytes)
    }

    func testTheDigestIsTheFullSHA256() {
        let long = MCPOwner.sessionID(for: String(repeating: "A", count: 200))
        XCTAssertEqual(long,
                       "h:70d3bf8b0b9d83a61012f35fbf460c4207063fe31b4d6178390fe3b721cc03f7")
        XCTAssertEqual(MCPOwner.sessionID(for: "req\n1"),
                       "h:f2c58ac68d6256230da9600a114cfae2f0d540c32088f29830c31f0ea2324d9f")
    }

    func testTwoDifferentHostileIDsStayDistinct() {
        let a = MCPOwner.owner(requestID: String(repeating: "A", count: 200))
        let b = MCPOwner.owner(requestID: String(repeating: "B", count: 200))
        let c = MCPOwner.owner(requestID: String(repeating: "A", count: 201))
        XCTAssertNotEqual(a, b)
        XCTAssertNotEqual(a, c)
    }

    func testAnEmptyIDStillProducesAUsableOwner() {
        let owner = MCPOwner.owner(requestID: "")
        guard case .mcp(let sessionID) = owner else { return XCTFail("必须是 .mcp") }
        XCTAssertFalse(sessionID.isEmpty, "空 sessionID 会让所有空 id 的请求共用一个 owner")
    }

    func testTheMappingUsesNothingButTheRequestID() throws {
        let text = try code(of: "Sources/FlashFindCore/MCP/MCPOwner.swift")
        XCTAssertTrue(text.contains("requestID"), "没读到映射文件，这条断言会假绿")
        for marker in ["clientInfo", "clientName", "processIdentifier", "pid", "argv", "NSUserName"] {
            XCTAssertFalse(text.contains(marker), "映射里出现了 `\(marker)`：身份来源必须只有请求 id")
        }
    }

    func testTheAuthorityJobCarriesTheRequestID() {
        let job = AuthorityJob(id: "req-42", op: .locate, arguments: [:])
        XCTAssertEqual(job.id, "req-42")
        XCTAssertEqual(job.owner, MCPOwner.owner(requestID: "req-42"),
                       "AuthorityJob.owner 必须等于映射结果——两处各算一遍就会出现第二种算法")
    }

    func testTheOwnerIsDerivedNotStored() throws {
        let text = try code(of: "Sources/FlashFindCore/MCP/AuthorityService.swift")
        XCTAssertTrue(text.contains("var owner: SearchOwner"), "owner 应当是计算属性")
        XCTAssertFalse(text.contains("let owner: SearchOwner"), "owner 不许被存成字段")
    }

    private var clientRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func code(of relativePath: String) throws -> String {
        let url = clientRoot.appendingPathComponent(relativePath)
        return try String(contentsOf: url, encoding: .utf8)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
    }
}
