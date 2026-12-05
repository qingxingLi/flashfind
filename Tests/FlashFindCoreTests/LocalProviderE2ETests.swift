import XCTest
import CryptoKit
@testable import FlashFindCore

@MainActor
final class LocalProviderE2ETests: XCTestCase {

    private final class ObservedLocalProvider: SearchProvider, @unchecked Sendable {
        let source: SearchSource
        private let inner: LocalSearchProvider
        private(set) var owners: [SearchOwner] = []
        private(set) var cancelCalls: [UUID] = []

        init(_ inner: LocalSearchProvider) {
            self.inner = inner
            self.source = inner.source
        }

        func search(_ text: String, queryID: UUID, owner: SearchOwner,
                    emit: @escaping @MainActor (ProviderEvent) -> Void) async {
            owners.append(owner)
            await inner.search(text, queryID: queryID, owner: owner, emit: emit)
        }

        func search(_ text: String, queryID: UUID,
                    emit: @escaping @MainActor (ProviderEvent) -> Void) async {
            owners.append(.ui)
            await inner.search(text, queryID: queryID, emit: emit)
        }

        func cancel(queryID: UUID) {
            cancelCalls.append(queryID)
            inner.cancel(queryID: queryID)
        }
    }

    private final class RecordedEvents: @unchecked Sendable {
        private(set) var states: [ProviderSearchState] = []
        private(set) var results: [SearchResult] = []
        var terminal: ProviderSearchState? {
            switch states.last {
            case .completed, .cancelled, .failed, .timedOut, .truncated: return states.last
            default: return nil
            }
        }
        func record(_ event: ProviderEvent) {
            states.append(event.state)
            results.append(contentsOf: event.results)
        }
    }

    private var root = ""
    private var path = ""
    private var listeners: [AuthorityListener] = []

    override func setUpWithError() throws {
        root = "/tmp/ff-e2e-\(UUID().uuidString.prefix(8))"
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        path = root + "/authority.sock"
    }

    override func tearDown() {
        for listener in listeners { listener.stop() }
        listeners = []
        try? FileManager.default.removeItem(atPath: root)
    }

    private func assemble(folders: [URL]) throws
        -> (provider: ObservedLocalProvider, scheduler: SearchScheduler, link: UnixSocketAuthorityLink) {
        let local = LocalSearchProvider()
        local.mode = .selectedFolders
        local.folders = folders
        let provider = ObservedLocalProvider(local)
        let scheduler = SearchScheduler(providers: [provider])
        let service = RoutingAuthorityService(
            settings: { AIAccessSettings(isEnabled: true, allowedSources: ["local_mac"]) },
            sources: { [AuthoritySource(id: "local_mac", name: "This Mac",
                                        execution: SourceExecutionHandle(provider: provider,
                                                                         scheduler: scheduler))] })
        let listener = AuthorityListener(path: path, service: service, log: { _ in })
        XCTAssertTrue(listener.start().isListening, "监听没起来")
        listeners.append(listener)
        return (provider, scheduler, UnixSocketAuthorityLink(path: path))
    }

    private func touch(_ relative: String) throws {
        let full = root + "/" + relative
        let dir = (full as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        XCTAssertTrue(FileManager.default.createFile(atPath: full, contents: Data("x".utf8)),
                      "建文件失败：\(full)")
    }

    private func located(_ outcome: ToolOutcome) throws -> [String: Any] {
        guard case .success(let json) = outcome else {
            XCTFail("不是成功结果：\(outcome)")
            throw NotSuccess()
        }
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    }

    private struct NotSuccess: Error {}

    private func goldenFileID(sourceID: String, absolutePath: String) -> String {

        let rel = absolutePath.split(separator: "/", omittingEmptySubsequences: true)
            .joined(separator: "/").precomposedStringWithCanonicalMapping
        var preimage = Data(sourceID.utf8)
        preimage.append(0x1F)
        preimage.append(contentsOf: Data("path:".utf8))
        preimage.append(contentsOf: Data(rel.utf8))
        let digest = SHA256.hash(data: preimage).map { String(format: "%02x", $0) }.joined()
        return "ff1_" + String(digest.prefix(32))
    }

    private func waitForTerminal(_ events: RecordedEvents) async throws {
        for _ in 0..<1500 {
            if events.terminal != nil { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("GUI 搜索 15 秒没有落终态：\(events.states)")
    }

    func testALocalFolderFileComesBackWithAGoldenFileIDThroughTheWholeStack() async throws {
        try touch("目录A/年度报告.pdf")

        let finder = FileManager.default.enumerator(at: URL(fileURLWithPath: root),
                                                    includingPropertiesForKeys: nil)
        var observed: String?
        while let url = finder?.nextObject() as? URL {
            if url.lastPathComponent == "年度报告.pdf" { observed = url.path; break }
        }
        let absolute = try XCTUnwrap(observed, "独立枚举没找到 fixture 文件")
        let (provider, _, link) = try assemble(folders: [URL(fileURLWithPath: root)])

        let body = try located(await link.call(tool: "locate",
                                               arguments: ToolArguments(["query": .string("报告")])))
        XCTAssertEqual(body["truncated"] as? Bool, false)
        let hits = try XCTUnwrap(body["results"] as? [[String: Any]])
        XCTAssertEqual(hits.count, 1, "临时目录里只有一个名字含「报告」的文件：\(hits)")

        let hit = hits[0]
        XCTAssertEqual(hit["source_id"] as? String, "local_mac", "③ source_id")
        XCTAssertEqual(hit["kind"] as? String, "file")

        let expectedRelative = absolute.split(separator: "/", omittingEmptySubsequences: true)
            .joined(separator: "/").precomposedStringWithCanonicalMapping
        XCTAssertEqual(hit["relative_path"] as? String, expectedRelative,
                       "② 相对 `/` 的词法路径，无前导斜杠")
        XCTAssertEqual(hit["file_id"] as? String,
                       goldenFileID(sourceID: "local_mac", absolutePath: absolute),
                       "① 与独立计算的 golden 一致")

        XCTAssertEqual(provider.owners.count, 1, "一次 locate 只许打到 provider 一次")
        guard case .mcp(let session) = provider.owners[0] else {
            return XCTFail("MCP locate 的 owner 必须是 .mcp，实际 \(provider.owners[0])")
        }
        XCTAssertFalse(session.isEmpty)
    }

    func testSixRealFilesWithLimitTwoProveTheExecutorObservedTheThird() async throws {
        for i in 1...6 { try touch("batch/年报\(i).pdf") }
        let (_, _, link) = try assemble(folders: [URL(fileURLWithPath: root)])

        let body = try located(await link.call(
            tool: "locate",
            arguments: ToolArguments(["query": .string("年报"), "limit": .integer(2)])))
        XCTAssertEqual(body["limit_applied"] as? Int, 2)
        XCTAssertEqual(body["truncated"] as? Bool, true,
                       "6 条合格候选只返回 2 条，必须如实说还有更多")
        XCTAssertEqual((body["results"] as? [[String: Any]])?.count, 2)
    }

    func testAUIRequestAndAnMCPLocateDoNotCancelEachOther() async throws {
        for i in 0..<2000 { try touch("noise/file\(String(format: "%04d", i)).dat") }
        try touch("目录A/年度报告.pdf")
        let (provider, scheduler, link) = try assemble(folders: [URL(fileURLWithPath: root)])

        async let mcpOutcome = link.call(tool: "locate",
                                         arguments: ToolArguments(["query": .string("报告")]))

        for _ in 0..<1500 where provider.owners.isEmpty {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertFalse(provider.owners.isEmpty, "MCP locate 没有到达 provider")

        let gui = RecordedEvents()
        scheduler.submit(text: "报告", queryID: UUID(), owner: .ui,
                         sources: ["local_mac"], emit: { gui.record($0) })
        try await waitForTerminal(gui)

        let mcpBody = try located(try await mcpOutcome)
        XCTAssertEqual(provider.owners.count, 2, "两条请求各打一次 provider")
        XCTAssertTrue(provider.cancelCalls.isEmpty,
                      "观察层看到了取消：\(provider.cancelCalls)")
        XCTAssertEqual((mcpBody["results"] as? [[String: Any]])?.count, 1, "MCP 那条不许被 GUI 取代")
        XCTAssertTrue(gui.results.contains { $0.name == "年度报告.pdf" },
                      "GUI 那条也要拿到结果：\(gui.results.map(\.name))")
    }

    func testTwoConcurrentMCPLocatesOnOneSourceBothFinish() async throws {
        try touch("目录A/年度报告.pdf")
        let (provider, _, link) = try assemble(folders: [URL(fileURLWithPath: root)])

        async let first = link.call(tool: "locate",
                                    arguments: ToolArguments(["query": .string("报告")]))
        async let second = link.call(tool: "locate",
                                     arguments: ToolArguments(["query": .string("报告")]))
        let bodies = try [located(try await first), located(try await second)]

        XCTAssertEqual(provider.owners.count, 2)

        XCTAssertNotEqual(provider.owners[0], provider.owners[1],
                          "两条 wire 请求不许共享一个 owner")
        XCTAssertTrue(provider.cancelCalls.isEmpty,
                      "排队不等于取消，观察层不该看到 cancel：\(provider.cancelCalls)")
        for body in bodies {
            XCTAssertEqual(body["truncated"] as? Bool, false)
            XCTAssertEqual((body["results"] as? [[String: Any]])?.count, 1)
        }
    }

    func testAProviderFailureIsNotAnEmptySuccess() async throws {
        let (provider, _, link) = try assemble(folders: [])

        let outcome = await link.call(tool: "locate",
                                      arguments: ToolArguments(["query": .string("报告")]))
        guard case .failure(let code, _) = outcome else {
            return XCTFail("provider 失败必须以失败形态回到 wire，实际 \(outcome)")
        }
        XCTAssertEqual(code, "source_unavailable",
                       "LocalFolderSearch 抛「请选择要搜索的本机文件夹」要映射成 unavailable")
        XCTAssertTrue(provider.cancelCalls.isEmpty, "failed 不是 cancelled")
    }

    func testSpotlightSmokeOnTheWholeMac() async throws {

        let spotlight = LocalSearchProvider()
        spotlight.mode = .spotlight
        let observed = ObservedLocalProvider(spotlight)
        let scheduler = SearchScheduler(providers: [observed])
        let service = RoutingAuthorityService(
            settings: { AIAccessSettings(isEnabled: true, allowedSources: ["local_mac"]) },
            sources: { [AuthoritySource(id: "local_mac", name: "This Mac",
                                        execution: SourceExecutionHandle(provider: observed,
                                                                         scheduler: scheduler))] })
        let listener = AuthorityListener(path: path + "-spotlight", service: service, log: { _ in })
        XCTAssertTrue(listener.start().isListening)
        listeners.append(listener)
        let spotlightLink = UnixSocketAuthorityLink(path: path + "-spotlight")

        let outcome = await spotlightLink.call(
            tool: "locate",
            arguments: ToolArguments(["query": .string("Safari"), "limit": .integer(3)]))

        switch outcome {
        case .success(let json):
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])

            let hits = (body["results"] as? [[String: Any]]) ?? []
            XCTAssertLessThanOrEqual(hits.count, body["limit_applied"] as? Int ?? 0)
            if body["truncated"] as? Bool == true {
                XCTAssertGreaterThanOrEqual(hits.count, 1, "说还有更多，就必须真的返回了一些")
            }
        case .failure(let code, _):
            if code == "timeout" {
                throw XCTSkip("Spotlight 查询超时（mds 慢），链路本身没红")
            }
            if code == "source_unavailable" {
                throw XCTSkip("本机 Spotlight 索引不可用，smoke 无法进行")
            }
            XCTFail("Spotlight smoke 意外失败：\(code)")
        }
    }
}
