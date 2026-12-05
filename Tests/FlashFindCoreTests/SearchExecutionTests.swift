import XCTest
@testable import FlashFindCore

@MainActor
final class SearchExecutionTests: XCTestCase {

    private let mac = "local_mac"
    private let work = "src_nas_work"

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func timing(budget: TimeInterval = 3) -> LocateExecutor.Timing {
        LocateExecutor.Timing(budget: budget, now: { self.now })
    }

    final class ScriptedProvider: SearchProvider, @unchecked Sendable {

        let source: SearchSource
        private let rows: [SearchResult]
        private let state: ProviderSearchState
        private let delay: Duration?

        private(set) var searchCount = 0
        private(set) var owners: [SearchOwner] = []

        init(id: String,
             rows: [SearchResult] = [],
             state: ProviderSearchState = .completed,
             delay: Duration? = nil) {
            self.source = SearchSource(id: id, name: id, type: .nas, displayName: id)
            self.rows = rows
            self.state = state
            self.delay = delay
        }

        func search(_ text: String, queryID: UUID, owner: SearchOwner,
                    emit: @escaping @MainActor (ProviderEvent) -> Void) async {
            searchCount += 1
            owners.append(owner)
            if let delay { try? await Task.sleep(for: delay) }
            emit(ProviderEvent(queryID: queryID, sourceID: source.id, state: .searching))
            emit(ProviderEvent(queryID: queryID, sourceID: source.id, results: rows, state: state))
        }

        func search(_ text: String, queryID: UUID,
                    emit: @escaping @MainActor (ProviderEvent) -> Void) async {
            await search(text, queryID: queryID, owner: .ui, emit: emit)
        }

        func cancel(queryID: UUID) {}
    }

    private func row(_ path: String, kind: String = "file", modified: Date? = nil) -> SearchResult {
        var result = SearchResult(id: path,
                                  name: (path as NSString).lastPathComponent,
                                  relativePath: path,
                                  sourceID: nil,
                                  sourceName: "",
                                  kind: kind,
                                  size: 1,
                                  localURL: nil)
        result.modifiedDate = modified
        return result
    }

    private func snapshot(_ providers: [ScriptedProvider]) -> AuthorizedSourceSnapshot {
        let shared = SearchScheduler(providers: providers)
        let registry = providers.map {
            AuthoritySource(id: $0.source.id,
                            name: "Source \($0.source.id)",
                            execution: SourceExecutionHandle(provider: $0, scheduler: shared))
        }
        let scope = AuthorizationScope(granting: .allow(sources: providers.map(\.source.id),
                                                        warnings: []))!
        return AuthorizedSourceSnapshot(scope: scope, registry: registry)
    }

    private func search(_ executor: LocateExecutor,
                        _ snapshot: AuthorizedSourceSnapshot,
                        query: String = "报告",
                        limit: Int = 10) async -> LocateExecutor.Run {
        await executor.runSearch(query: query,
                                 application: LimitApplication(applied: limit, wasClamped: false),
                                 snapshot: snapshot,
                                 owner: .mcp(sessionID: "search"))
    }

    private func payload(_ outcome: ToolOutcome) throws -> [String: Any] {
        guard case .success(let json) = outcome else {
            XCTFail("不是成功结果：\(outcome)")
            throw Failure()
        }
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    }

    private func payload(_ run: LocateExecutor.Run) throws -> [String: Any] {
        try payload(run.outcome)
    }

    private func hits(_ body: [String: Any]) -> [[String: Any]] {
        (body["results"] as? [[String: Any]]) ?? []
    }

    private func names(_ body: [String: Any]) -> [String] {
        hits(body).compactMap { $0["name"] as? String }
    }

    private struct Failure: Error {}

    func testEachHitHasExactlyFiveFields() async throws {
        let provider = ScriptedProvider(id: work, rows: [row("归档/报告.pdf")])
        let body = try payload(await search(LocateExecutor(timing: timing()), snapshot([provider])))

        let hit = try XCTUnwrap(hits(body).first)
        XCTAssertEqual(Set(hit.keys),
                       ["file_id", "name", "relative_path", "source_id", "kind"],
                       "search 的字段集合变了：\(hit.keys.sorted())")
        XCTAssertEqual(body["limit_applied"] as? Int, 10)
        XCTAssertEqual(body["truncated"] as? Bool, false)
        XCTAssertEqual(body["warnings"] as? [String], [])
    }

    func testTheFileIDAgreesWithLocate() async throws {
        let rows = [row("归档/报告.pdf")]
        let provider = ScriptedProvider(id: work, rows: rows)
        let executor = LocateExecutor(timing: timing())
        let snap = snapshot([provider])

        let searchBody = try payload(await search(executor, snap))
        let locate = await executor.run(query: "报告",
                                        kind: nil,
                                        modifiedAfter: nil,
                                        application: LimitApplication(applied: 5, wasClamped: false),
                                        snapshot: snap,
                                        owner: .mcp(sessionID: "locate"))
        let locateBody = try payload(locate.outcome)

        XCTAssertEqual(hits(searchBody).first?["file_id"] as? String,
                       (locateBody["results"] as? [[String: Any]])?.first?["file_id"] as? String)
        XCTAssertEqual(hits(searchBody).first?["relative_path"] as? String, "归档/报告.pdf")
    }

    func testHitsAreOrderedByLexicalRankThenPath() async throws {
        let provider = ScriptedProvider(id: work, rows: [
            row("报告归档/年报.pdf"),
            row("归档/季度报告清单.pdf"),
            row("归档/报告-2026.pdf"),
            row("报告", kind: "directory"),
        ])
        let body = try payload(await search(LocateExecutor(timing: timing()), snapshot([provider])))

        XCTAssertEqual(names(body), ["报告", "报告-2026.pdf", "季度报告清单.pdf", "年报.pdf"])
    }

    func testTheTwoToolsOrderTheSameInputDifferently() async throws {
        let old = row("归档/报告A-旧.pdf",
                      modified: Date(timeIntervalSince1970: 1_420_000_000))
        let fresh = row("归档/报告B-新.pdf", modified: now)
        let executor = LocateExecutor(timing: timing())
        let snap = snapshot([ScriptedProvider(id: work, rows: [old, fresh])])

        let searchNames = names(try payload(await search(executor, snap)))
        XCTAssertEqual(searchNames, ["报告A-旧.pdf", "报告B-新.pdf"],
                       "search 必须是纯 lexical 顺序（同档按路径），不看修改时间")

        let locateRun = await executor.run(query: "报告",
                                           kind: nil,
                                           modifiedAfter: nil,
                                           application: LimitApplication(applied: 5, wasClamped: false),
                                           snapshot: snap,
                                           owner: .mcp(sessionID: "locate"))
        let locateNames = (try payload(locateRun.outcome)["results"] as? [[String: Any]])?
            .compactMap { $0["name"] as? String }
        XCTAssertEqual(locateNames, ["报告B-新.pdf", "报告A-旧.pdf"],
                       "locate 应当把刚改过的提前；两个 Tool 的顺序不该一样")
    }

    func testOneMoreCandidateThanTheLimitIsTruncated() async throws {
        let rows = (1...11).map { row("归档/报告-\($0).pdf") }
        let provider = ScriptedProvider(id: work, rows: rows)
        let run = await search(LocateExecutor(timing: timing()), snapshot([provider]), limit: 10)
        let body = try payload(run.outcome)

        XCTAssertEqual(hits(body).count, 10)
        XCTAssertEqual(body["truncated"] as? Bool, true)
        XCTAssertEqual(run.report.candidates, 11, "执行层提前砍了候选：truncated 永远算不出来")
    }

    func testExactlyTheLimitIsNotTruncated() async throws {
        let rows = (1...10).map { row("归档/报告-\($0).pdf") }
        let provider = ScriptedProvider(id: work, rows: rows)
        let body = try payload(await search(LocateExecutor(timing: timing()),
                                            snapshot([provider]), limit: 10))
        XCTAssertEqual(body["truncated"] as? Bool, false)
    }

    func testDuplicateFileIDsCollapseIntoOneHit() async throws {
        let provider = ScriptedProvider(id: work,
                                        rows: [row("归档/报告.pdf"), row("归档/报告.pdf")])
        let run = await search(LocateExecutor(timing: timing()), snapshot([provider]))

        XCTAssertEqual(names(try payload(run.outcome)), ["报告.pdf"])
        XCTAssertEqual(run.report.mergedDuplicates, 1)
    }

    func testNoHitsIsSuccessNotFailure() async throws {
        let provider = ScriptedProvider(id: work, rows: [])
        let run = await search(LocateExecutor(timing: timing()), snapshot([provider]))
        let body = try payload(run.outcome)

        XCTAssertEqual(hits(body).count, 0)
        XCTAssertEqual(body["truncated"] as? Bool, false)
        XCTAssertEqual(body["warnings"] as? [String], [])
    }

    func testFoldersAreReturnedWithKindFolder() async throws {
        let provider = ScriptedProvider(id: work,
                                        rows: [row("归档/报告归档", kind: "directory")])
        let body = try payload(await search(LocateExecutor(timing: timing()), snapshot([provider])))

        XCTAssertEqual(hits(body).first?["kind"] as? String, "folder")
    }

    func testAPartiallyFailingSearchStillReturnsHits() async throws {
        let ok = ScriptedProvider(id: mac, rows: [row("Users/x/报告.pdf")])
        let dead = ScriptedProvider(id: work, state: .failed)
        let body = try payload(await search(LocateExecutor(timing: timing()), snapshot([ok, dead])))

        XCTAssertEqual(names(body), ["报告.pdf"])
        XCTAssertEqual(body["warnings"] as? [String], ["source_unavailable:\(work)"])
    }

    func testEverySourceFailingReturnsAnError() async throws {
        let dead = ScriptedProvider(id: work, state: .failed)
        let run = await search(LocateExecutor(timing: timing()), snapshot([dead]))

        guard case .failure(let code, _) = run.outcome else {
            return XCTFail("全部来源失败时必须返回错误：\(run.outcome)")
        }
        XCTAssertEqual(code, LocateFailureCode.sourceUnavailable.rawValue)
    }

    func testSearchUsesTheOwnerItWasGiven() async throws {
        let provider = ScriptedProvider(id: work, rows: [row("归档/报告.pdf")])
        let owner = SearchOwner.mcp(sessionID: "wire-7")

        _ = await LocateExecutor(timing: timing())
            .runSearch(query: "报告",
                       application: LimitApplication(applied: 10, wasClamped: false),
                       snapshot: snapshot([provider]),
                       owner: owner)

        XCTAssertEqual(provider.owners, [owner])
    }
}
