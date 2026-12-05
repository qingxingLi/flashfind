import XCTest
@testable import FlashFindCore

@MainActor
final class SearchFormatFilterTests: XCTestCase {

    private final class RecordingBridge: MyNASBridgeTransport {
        var files: [[String: Any]] = []
        private(set) var searchFields: [String: Any] = [:]
        private(set) var calls: [String] = []

        func request(_ command: String, sourceID: String, queryID: String,
                     fields: [String: Any], event: (([String: Any]) -> Void)?) async throws -> [String: Any] {
            calls.append(command)
            switch command {
            case "discover": return ["event": "capabilities"]
            case "login": return ["event": "authState", "state": "scopeReady", "isManager": false]
            case "selectScope": return ["event": "scopeState", "state": "scopeReady", "scopes": ["/共享"]]
            case "search":
                searchFields = fields
                event?(["event": "batch", "sourceID": sourceID, "queryID": queryID, "files": files])
                return ["resultState": "completed", "isComplete": true]
            default: return [:]
            }
        }
    }

    private func readyProvider(_ bridge: RecordingBridge) async throws -> NASSearchProvider {
        let subject = NASSearchProvider(
            bridge: bridge,
            config: NASSourceConfig(host: "192.168.1.96", port: 5001,
                                    username: "nasuser", scopes: ["/共享"]),
            port: 5001)
        try await subject.login(account: "nasuser", password: "p")
        _ = try await subject.selectScopes(["/共享"])
        XCTAssertTrue(subject.ready, "前置：应已就绪")
        return subject
    }

    private func row(_ name: String) -> [String: Any] {
        ["id": "1:" + name, "fileType": "file", "name": name, "path": "/共享/" + name]
    }

    private func search(_ text: String, files: [[String: Any]] = []) async throws
    -> (fields: [String: Any], names: [String], ranks: [Int]) {
        let bridge = RecordingBridge()
        let provider = try await readyProvider(bridge)
        bridge.files = files.map { $0.merging(["sourceID": provider.source.id]) { _, new in new } }
        var names: [String] = []
        var ranks: [Int] = []
        await provider.search(text, queryID: UUID()) { event in
            names.append(contentsOf: event.results.map { $0.name })
            ranks.append(contentsOf: event.results.map { $0.rank })
        }
        return (bridge.searchFields, names, ranks)
    }

    func testFormatWordIsStrippedFromPattern() async throws {
        let out = try await search("测试报告 ppt")
        XCTAssertEqual(out.fields["query"] as? String, "测试报告")
    }

    func testFormatWordBeforeKeywordParsesTheSame() async throws {
        let out = try await search("ppt 测试报告")
        XCTAssertEqual(out.fields["query"] as? String, "测试报告")
    }

    func testPlainQueryIsUntouched() async throws {
        let out = try await search("测试报告")
        XCTAssertEqual(out.fields["query"] as? String, "测试报告")
    }

    func testOnlyFormatWordUsesWildcardPattern() async throws {
        let out = try await search("ppt")
        XCTAssertEqual(out.fields["query"] as? String, "*")
    }

    func testResultsKeepOnlyRequestedFormats() async throws {
        let files = [row("测试报告.ppt"), row("测试报告.pptx"),
                     row("测试报告.docx"), row("测试报告.pdf"), row("测试报告")]
        let out = try await search("测试报告 ppt", files: files)
        XCTAssertEqual(Set(out.names), ["测试报告.ppt", "测试报告.pptx"])
    }

    func testPlainQueryKeepsEveryResult() async throws {
        let files = [row("测试报告.ppt"), row("测试报告.docx")]
        let out = try await search("测试报告", files: files)
        XCTAssertEqual(Set(out.names), ["测试报告.ppt", "测试报告.docx"])
    }

    func testPPSBareWordKeepsFilesWhoseNameContainsPPS() async throws {
        let target = "1.CL.017-PPS(黑色)原料-A2.pdf"
        let legacy = "旧放映.pps"
        let files = [row(target), row("测试报告.pptx"), row(legacy)]
        let out = try await search("pps", files: files)
        XCTAssertEqual(out.fields["query"] as? String, "pps",
                       "裸写 pps 该按名字关键词下发，不能变成 *")
        XCTAssertTrue(out.names.contains(target), "名字含 PPS 的 PDF 必须留在结果里")
        XCTAssertTrue(out.names.contains(legacy), "真正的 .pps 文件也不能丢")
    }

    func testOrdinaryFormatWordStillFilters() async throws {
        let out = try await search("pdf", files: [row("测试报告.pdf"), row("测试报告.docx")])
        XCTAssertEqual(out.fields["query"] as? String, "*")
        XCTAssertEqual(Set(out.names), ["测试报告.pdf"])
    }

    func testRankUsesStrippedKeywords() async throws {
        let out = try await search("测试报告 ppt", files: [row("测试报告.ppt")])
        XCTAssertEqual(out.ranks, [0])
        XCTAssertLessThan(out.ranks[0], 4)
    }

    func testAppSearchStaysQuietWithFormatFilter() async {
        let provider = AppSearchProvider(limit: 10, scan: {
            [AppSearchCandidate(name: "Keynote", url: URL(fileURLWithPath: "/Applications/Keynote.app"))]
        })
        var count = 0
        await provider.search("keynote ppt", queryID: UUID()) { event in count += event.results.count }
        XCTAssertEqual(count, 0, "带格式限制时不该返回应用：应用没有扩展名")
    }

    func testAppSearchStillWorksWithoutFormatFilter() async {
        let provider = AppSearchProvider(limit: 10, scan: {
            [AppSearchCandidate(name: "Keynote", url: URL(fileURLWithPath: "/Applications/Keynote.app"))]
        })
        var count = 0
        await provider.search("keynote", queryID: UUID()) { event in count += event.results.count }
        XCTAssertEqual(count, 1)
    }
}
