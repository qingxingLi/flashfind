import XCTest
@testable import FlashFindCore

@MainActor
final class LocateManyExecutionTests: XCTestCase {

    private let mac = "local_mac"
    private let work = "src_nas_work"
    private let archive = "src_nas_archive"

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func timing(budget: TimeInterval = 3) -> LocateExecutor.Timing {
        LocateExecutor.Timing(budget: budget, now: { self.now })
    }

    final class ScriptedProvider: SearchProvider, @unchecked Sendable {

        let source: SearchSource

        private let rows: [String: [SearchResult]]
        private let states: [String: ProviderSearchState]
        private let delays: [String: Duration]
        private let hangs: Set<String>

        private(set) var owners: [SearchOwner] = []
        private(set) var texts: [String] = []
        private(set) var queryIDs: [UUID] = []
        private(set) var cancelled: [UUID] = []

        init(id: String,
             rows: [String: [SearchResult]] = [:],
             states: [String: ProviderSearchState] = [:],
             delays: [String: Duration] = [:],
             hangs: Set<String> = []) {
            self.source = SearchSource(id: id, name: id, type: .nas, displayName: id)
            self.rows = rows
            self.states = states
            self.delays = delays
            self.hangs = hangs
        }

        func search(_ text: String, queryID: UUID, owner: SearchOwner,
                    emit: @escaping @MainActor (ProviderEvent) -> Void) async {
            owners.append(owner)
            texts.append(text)
            queryIDs.append(queryID)

            if let delay = delays[text] { try? await Task.sleep(for: delay) }
            if hangs.contains(text) {

                for _ in 0..<100 where !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(20))
                }
                return
            }

            await Task.yield()
            emit(ProviderEvent(queryID: queryID, sourceID: source.id, state: .searching))
            emit(ProviderEvent(queryID: queryID,
                               sourceID: source.id,
                               results: rows[text] ?? [],
                               state: states[text] ?? .completed))
        }

        func search(_ text: String, queryID: UUID,
                    emit: @escaping @MainActor (ProviderEvent) -> Void) async {
            await search(text, queryID: queryID, owner: .ui, emit: emit)
        }

        func cancel(queryID: UUID) { cancelled.append(queryID) }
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

    private func run(_ executor: LocateExecutor,
                     _ snapshot: AuthorizedSourceSnapshot,
                     queries: [String],
                     limit: Int = 3,
                     owner: SearchOwner = .mcp(sessionID: "many")) async -> LocateExecutor.Run {
        await executor.runMany(queries: queries,
                               application: LimitApplication(applied: limit, wasClamped: false),
                               snapshot: snapshot,
                               owner: owner)
    }

    private func payload(_ outcome: ToolOutcome) throws -> [String: Any] {
        guard case .success(let json) = outcome else {
            XCTFail("不是成功结果：\(outcome)")
            throw Failure()
        }
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    }

    private func groups(_ body: [String: Any]) throws -> [[String: Any]] {
        try XCTUnwrap(body["queries"] as? [[String: Any]], "没有 queries 分组：\(body)")
    }

    private func group(_ list: [[String: Any]], _ index: Int) throws -> [String: Any] {
        guard index < list.count else {
            XCTFail("分组数不足：要第 \(index + 1) 组，实际只有 \(list.count) 组")
            throw Failure()
        }
        return list[index]
    }

    private func names(_ group: [String: Any]) -> [String] {
        (group["results"] as? [[String: Any]])?.compactMap { $0["name"] as? String } ?? []
    }

    private struct Failure: Error {}

    func testGroupsFollowTheInputOrderNotTheCompletionOrder() async throws {
        let provider = ScriptedProvider(
            id: work,
            rows: ["丙": [row("归档/丙.pdf")],
                   "甲": [row("归档/甲.pdf")],
                   "乙": [row("归档/乙.pdf")]],
            delays: ["丙": .milliseconds(120)])

        let run = await run(LocateExecutor(timing: timing()), snapshot([provider]),
                            queries: ["丙", "甲", "乙"])
        let body = try payload(run.outcome)
        let list = try groups(body)

        XCTAssertEqual(list.compactMap { $0["query"] as? String }, ["丙", "甲", "乙"])
        XCTAssertEqual(list.map { names($0) }, [["丙.pdf"], ["甲.pdf"], ["乙.pdf"]],
                       "分组的顺序或内容串位了：\(list)")
        XCTAssertEqual(body["limit_applied"] as? Int, 3)
        for group in list {
            XCTAssertNil(group["limit_applied"],
                         "每组的 limit 是同一个 per_query_limit，别在组里再抄一份")
        }
    }

    func testEveryGroupHasItsOwnTruncatedWindow() async throws {
        let four = (1...4).map { row("归档/甲-\($0).pdf") }
        let two = (1...2).map { row("归档/乙-\($0).pdf") }
        let provider = ScriptedProvider(id: work, rows: ["甲": four, "乙": two])

        let run = await run(LocateExecutor(timing: timing()), snapshot([provider]),
                            queries: ["甲", "乙"], limit: 3)
        let list = try groups(try payload(run.outcome))

        XCTAssertEqual(names(try group(list, 0)).count, 3)
        XCTAssertEqual(try group(list, 0)["truncated"] as? Bool, true,
                       "甲有 4 条候选，limit 3，确实还有更多")
        XCTAssertEqual(names(try group(list, 1)).count, 2)
        XCTAssertEqual(try group(list, 1)["truncated"] as? Bool, false, "乙只有 2 条，没有第 4 条")
        XCTAssertEqual(run.report.candidates, 6, "诊断里的候选数是各组合计")
        XCTAssertEqual(run.report.returned, 5)
    }

    func testAllSubQueriesShareTheSameOwner() async throws {
        let a = ScriptedProvider(id: work, rows: ["甲": [row("a/甲.pdf")]])
        let b = ScriptedProvider(id: archive, rows: ["乙": [row("b/乙.pdf")]])
        let owner = SearchOwner.mcp(sessionID: "wire-42")

        _ = await run(LocateExecutor(timing: timing()), snapshot([a, b]),
                      queries: ["甲", "乙", "丙"], owner: owner)

        XCTAssertEqual(a.owners.count, 3)
        XCTAssertEqual(b.owners.count, 3)
        XCTAssertTrue(a.owners.allSatisfy { $0 == owner }, "子查询换了 owner：\(a.owners)")
        XCTAssertTrue(b.owners.allSatisfy { $0 == owner })
        XCTAssertEqual(Set(a.queryIDs).count, 3, "三条子查询必须各有自己的 queryID")
    }

    func testOneSubQueryUsesOneQueryIDAcrossSources() async throws {
        let a = ScriptedProvider(id: work, rows: ["甲": [row("a/甲.pdf")]])
        let b = ScriptedProvider(id: archive, rows: ["甲": [row("b/甲.pdf")]])

        _ = await run(LocateExecutor(timing: timing()), snapshot([a, b]), queries: ["甲"])

        XCTAssertEqual(a.queryIDs.count, 1)
        XCTAssertEqual(a.queryIDs, b.queryIDs, "同一条子查询在两个来源上必须是同一个 queryID")
    }

    func testFiveSubQueriesOnOneSourceAllComeBack() async throws {
        let queries = ["一", "二", "三", "四", "五"]
        let rows = Dictionary(uniqueKeysWithValues: queries.map { ($0, [row("归档/\($0).pdf")]) })
        let provider = ScriptedProvider(id: work, rows: rows)

        let run = await run(LocateExecutor(timing: timing()), snapshot([provider]), queries: queries)
        let list = try groups(try payload(run.outcome))

        XCTAssertEqual(list.count, 5)
        XCTAssertEqual(list.map { names($0) }, queries.map { ["\($0).pdf"] },
                       "有子查询被同 owner 的后续请求取代掉了：\(list)")
        XCTAssertTrue(provider.cancelled.isEmpty, "不该有任何取消：\(provider.cancelled)")
    }

    func testTheSubQueriesShareOneBudgetInsteadOfOneEach() async throws {
        let queries = ["一", "二", "三", "四", "五"]
        let provider = ScriptedProvider(id: work, hangs: ["一"])

        let started = Date()
        let run = await run(LocateExecutor(timing: timing(budget: 0.35)),
                            snapshot([provider]),
                            queries: queries)
        let elapsed = Date().timeIntervalSince(started)

        XCTAssertLessThan(elapsed, 0.9,
                          "5 条子查询各领了一份预算（总耗时 \(elapsed) s）：对外 10 s 契约会被突破")
        guard case .failure(let code, _) = run.outcome else {
            return XCTFail("全部来源超时应当返回错误：\(run.outcome)")
        }
        XCTAssertEqual(code, LocateFailureCode.timeout.rawValue)

        XCTAssertEqual(run.report.failures, ["timeout:\(work)"])
    }

    func testTheBudgetCouponShrinksWithTheClockInsteadOfStayingFull() {
        let fresh = Deadline(budget: 1.0)
        XCTAssertGreaterThan(fresh.remaining(), 0.9, "刚建好的券应当还剩几乎一整张")
        XCTAssertLessThanOrEqual(fresh.remaining(), 1.0)

        let half = Deadline(budget: 1.0, start: .now() - .milliseconds(400))
        XCTAssertLessThan(half.remaining(), 0.95,
                          "过了 0.4 s 还报「剩一整张」：预算永远用不完")
        XCTAssertGreaterThan(half.remaining(), 0.05)

        let expired = Deadline(budget: 0.1, start: .now() - .milliseconds(600))
        XCTAssertEqual(expired.remaining(), 0, accuracy: 0.0001,
                       "过期后必须报 0，不能是负数")
    }

    func testOneHangingSourceDoesNotHoldTheWholeCall() async throws {
        let fast = ScriptedProvider(id: work, rows: ["甲": [row("a/甲.pdf")], "乙": [row("a/乙.pdf")]])
        let slow = ScriptedProvider(id: archive, hangs: ["甲", "乙"])

        let started = Date()
        let run = await run(LocateExecutor(timing: timing(budget: 0.4)),
                            snapshot([fast, slow]),
                            queries: ["甲", "乙"])
        let elapsed = Date().timeIntervalSince(started)

        XCTAssertLessThan(elapsed, 1.0, "一次 locate_many 必须整体受预算约束")
        let body = try payload(run.outcome)
        XCTAssertEqual(try groups(body).map { names($0) }, [["甲.pdf"], ["乙.pdf"]])
        XCTAssertEqual(body["warnings"] as? [String], ["timeout:\(archive)"])
    }

    func testAQueryWithoutHitsStillGetsAnEmptyGroup() async throws {
        let provider = ScriptedProvider(id: work, rows: ["甲": [row("归档/甲.pdf")]])
        let run = await run(LocateExecutor(timing: timing()), snapshot([provider]), queries: ["甲", "乙"])

        let list = try groups(try payload(run.outcome))
        XCTAssertEqual(list.count, 2)
        XCTAssertEqual(names(try group(list, 0)), ["甲.pdf"])
        XCTAssertEqual(names(try group(list, 1)), [], "乙没有命中，但这一组必须在，且为空")
        XCTAssertEqual(try group(list, 1)["truncated"] as? Bool, false)
    }

    func testDuplicateQueryTextsKeepTheirOwnGroups() async throws {
        let provider = ScriptedProvider(id: work, rows: ["报告": [row("归档/报告.pdf")]])
        let run = await run(LocateExecutor(timing: timing()), snapshot([provider]), queries: ["报告", "报告"])

        let list = try groups(try payload(run.outcome))
        XCTAssertEqual(list.count, 2)
        XCTAssertEqual(list.map { names($0) }, [["报告.pdf"], ["报告.pdf"]],
                       "同一个词的两条子查询把结果混到一起了：\(list)")
    }

    func testEverySourceFailingReturnsAnErrorInsteadOfEmptyGroups() async throws {
        let a = ScriptedProvider(id: work, states: ["甲": .failed, "乙": .failed])
        let b = ScriptedProvider(id: archive, states: ["甲": .failed, "乙": .failed])

        let run = await run(LocateExecutor(timing: timing()), snapshot([a, b]), queries: ["甲", "乙"])
        guard case .failure(let code, let message) = run.outcome else {
            return XCTFail("全部来源失败时必须返回错误：\(run.outcome)")
        }
        XCTAssertEqual(code, LocateFailureCode.sourceUnavailable.rawValue)
        XCTAssertFalse(message.isEmpty)
    }

    func testPartialFailureIsReportedOncePerSource() async throws {
        let ok = ScriptedProvider(id: mac, rows: ["甲": [row("Users/x/甲.pdf")]])
        let dead = ScriptedProvider(id: work, states: ["甲": .failed, "乙": .failed])

        let run = await run(LocateExecutor(timing: timing()), snapshot([ok, dead]), queries: ["甲", "乙"])
        let body = try payload(run.outcome)

        XCTAssertEqual(body["warnings"] as? [String], ["source_unavailable:\(work)"],
                       "两条子查询各报一次就是同一句话说了两遍")
    }

    func testASourceWithoutAProviderIsReportedNotDropped() async throws {
        let ok = ScriptedProvider(id: mac, rows: ["甲": [row("Users/x/甲.pdf")]])
        let shared = SearchScheduler(providers: [ok])
        let registry = [
            AuthoritySource(id: mac, name: "mac",
                            execution: SourceExecutionHandle(provider: ok, scheduler: shared)),
            AuthoritySource(id: work, name: "work", execution: nil),
        ]
        let scope = AuthorizationScope(granting: .allow(sources: [mac, work], warnings: []))!
        let snapshot = AuthorizedSourceSnapshot(scope: scope, registry: registry)

        let run = await run(LocateExecutor(timing: timing()), snapshot, queries: ["甲"])
        let body = try payload(run.outcome)

        XCTAssertEqual(try groups(body).map { names($0) }, [["甲.pdf"]])
        XCTAssertEqual(body["warnings"] as? [String], ["source_unavailable:\(work)"])
        XCTAssertEqual(run.report.executedSources, 1)
    }
}
