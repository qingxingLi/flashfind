import XCTest
@testable import FlashFindCore

@MainActor
final class LocateExecutionTests: XCTestCase {

    private let mac = "local_mac"
    private let work = "src_nas_work"
    private let archive = "src_nas_private"

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func timing(budget: TimeInterval = 3) -> LocateExecutor.Timing {
        LocateExecutor.Timing(budget: budget, now: { self.now })
    }

    final class FakeProvider: SearchProvider, @unchecked Sendable {

        let source: SearchSource
        private let script: ([ProviderEvent]) -> [ProviderEvent]
        private var remainingHangs = 0

        private let gate = NSLock()
        private var hangWaiters: [CheckedContinuation<Void, Never>] = []
        private var hangReleased = false

        private(set) var searchCount = 0
        private(set) var owners: [SearchOwner] = []
        private(set) var cancelled: [UUID] = []

        private(set) var maxConcurrent = 0
        private var concurrent = 0

        init(id: String, events: @escaping ([ProviderEvent]) -> [ProviderEvent] = { _ in [] }) {
            self.source = SearchSource(id: id, name: id, type: .nas, displayName: id)
            self.script = events
        }

        @discardableResult
        func hang(_ times: Int = 1) -> FakeProvider {
            remainingHangs = times
            return self
        }

        func releaseHang() {
            gate.lock()
            hangReleased = true
            let waiters = hangWaiters
            hangWaiters = []
            gate.unlock()
            for waiter in waiters { waiter.resume() }
        }

        private func holdSlotUntilReleased() async {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                gate.lock()
                let alreadyReleased = hangReleased
                if !alreadyReleased { hangWaiters.append(continuation) }
                gate.unlock()
                if alreadyReleased { continuation.resume() }
            }
        }

        func search(_ text: String, queryID: UUID, owner: SearchOwner,
                    emit: @escaping @MainActor (ProviderEvent) -> Void) async {
            searchCount += 1
            owners.append(owner)
            concurrent += 1
            maxConcurrent = max(maxConcurrent, concurrent)
            defer { concurrent -= 1 }

            if remainingHangs > 0 {
                remainingHangs -= 1

                await holdSlotUntilReleased()
                return
            }

            await Task.yield()
            for event in script([ProviderEvent(queryID: queryID, sourceID: source.id, state: .searching)]) {
                emit(event)
            }
        }

        func search(_ text: String, queryID: UUID,
                    emit: @escaping @MainActor (ProviderEvent) -> Void) async {
            await search(text, queryID: queryID, owner: .ui, emit: emit)
        }

        func cancel(queryID: UUID) { cancelled.append(queryID) }
    }

    private func result(_ path: String, name: String? = nil, kind: String = "file",
                        modified: Date? = nil) -> SearchResult {
        var row = SearchResult(id: path, name: name ?? (path as NSString).lastPathComponent,
                              relativePath: path, sourceID: nil, sourceName: "",
                              kind: kind, size: 1, localURL: nil)
        row.modifiedDate = modified
        return row
    }

    private func events(_ rows: [SearchResult],
                        state: ProviderSearchState = .completed,
                        incomplete: Bool = false) -> ([ProviderEvent]) -> [ProviderEvent] {
        { prefix in
            var out = prefix
            out.append(ProviderEvent(queryID: prefix[0].queryID,
                                     sourceID: prefix[0].sourceID,
                                     results: rows,
                                     state: state,
                                     resultsIncomplete: incomplete))
            return out
        }
    }

    private func snapshot(_ providers: [FakeProvider],
                          allowed: [String]? = nil,
                          denied: [String] = [],
                          scheduler: SearchScheduler? = nil) -> AuthorizedSourceSnapshot {
        let ids = allowed ?? providers.map(\.source.id)
        let shared = scheduler ?? SearchScheduler(providers: providers)
        let registry = providers.map {
            AuthoritySource(id: $0.source.id,
                            name: "Source \($0.source.id)",
                            execution: SourceExecutionHandle(provider: $0, scheduler: shared))
        }
        let scope = AuthorizationScope(granting: .allow(sources: ids,
                                                        warnings: denied.map { "source_denied:\($0)" }))!
        return AuthorizedSourceSnapshot(scope: scope, registry: registry)
    }

    private func run(_ executor: LocateExecutor,
                     _ snapshot: AuthorizedSourceSnapshot,
                     query: String = "报告",
                     kind: FileKind? = nil,
                     modifiedAfter: Date? = nil,
                     limit: Int = 5,
                     owner: SearchOwner = .mcp(sessionID: "s1")) async -> LocateExecutor.Run {
        await executor.run(query: query,
                           kind: kind,
                           modifiedAfter: modifiedAfter,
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

    private func names(_ body: [String: Any]) -> [String]? {
        (body["results"] as? [[String: Any]])?.compactMap { $0["name"] as? String }
    }

    private func paths(_ body: [String: Any]) -> [String]? {
        (body["results"] as? [[String: Any]])?.compactMap { $0["relative_path"] as? String }
    }

    private struct Failure: Error {}

    func testOneMoreCandidateThanTheLimitIsTruncatedOnTheProductionPath() async throws {
        let rows = (1...21).map { result("归档/报告-\($0).pdf", name: "报告-\($0)") }
        let provider = FakeProvider(id: work, events: events(rows))
        let run = await run(LocateExecutor(timing: timing()), snapshot([provider]), limit: 20)

        let body = try payload(run.outcome)
        XCTAssertEqual((body["results"] as? [Any])?.count, 20)
        XCTAssertEqual(body["truncated"] as? Bool, true)
        XCTAssertEqual(body["limit_applied"] as? Int, 20)
        XCTAssertEqual(run.report.candidates, 21, "执行层提前砍了候选：truncated 永远算不出来")
        XCTAssertEqual(run.report.returned, 20)
    }

    func testExactlyTheLimitIsNotTruncatedOnTheProductionPath() async throws {
        let rows = (1...20).map { result("归档/报告-\($0).pdf", name: "报告-\($0)") }
        let provider = FakeProvider(id: work, events: events(rows))
        let run = await run(LocateExecutor(timing: timing()), snapshot([provider]), limit: 20)

        XCTAssertEqual(try payload(run.outcome)["truncated"] as? Bool, false)
        XCTAssertEqual(run.report.candidates, 20)
    }

    func testFewerCandidatesThanTheLimitIsNotTruncated() async throws {
        let rows = (1...3).map { result("归档/报告-\($0).pdf", name: "报告-\($0)") }
        let provider = FakeProvider(id: work, events: events(rows))
        let run = await run(LocateExecutor(timing: timing()), snapshot([provider]), limit: 20)

        let body = try payload(run.outcome)
        XCTAssertEqual(body["truncated"] as? Bool, false)
        XCTAssertEqual(body["limit_applied"] as? Int, 20)
    }

    func testProviderSideIncompletenessIsNotTruncated() async throws {
        let rows = (1...3).map { result("归档/报告-\($0).pdf", name: "报告-\($0)") }
        let provider = FakeProvider(id: work,
                                    events: events(rows, state: .truncated, incomplete: true))
        let run = await run(LocateExecutor(timing: timing()), snapshot([provider]), limit: 20)

        XCTAssertEqual(try payload(run.outcome)["truncated"] as? Bool, false,
                       "来源侧不完整被写成了 truncated")
        XCTAssertEqual(run.report.incompleteSources, [work])
    }

    func testOneSourceFailingYieldsResultsAndAWarning() async throws {
        let ok = FakeProvider(id: mac, events: events([result("Users/x/报告.pdf")]))
        let dead = FakeProvider(id: work, events: events([], state: .failed))
        let run = await run(LocateExecutor(timing: timing()), snapshot([ok, dead]))

        let body = try payload(run.outcome)
        XCTAssertEqual((body["results"] as? [Any])?.count, 1)
        XCTAssertEqual(body["warnings"] as? [String], ["source_unavailable:\(work)"])
    }

    func testACancelledSourceIsReportedEvenWhenAnotherSourceSucceeded() async throws {
        let ok = FakeProvider(id: mac, events: events([result("Users/x/报告.pdf")]))
        let cancelled = FakeProvider(id: work, events: events([], state: .cancelled))
        let run = await run(LocateExecutor(timing: timing()), snapshot([ok, cancelled]))

        let body = try payload(run.outcome)
        XCTAssertEqual((body["results"] as? [Any])?.count, 1, "成功来源的结果不许丢")
        XCTAssertEqual(body["warnings"] as? [String], ["internal_error:\(work)"])
    }

    func testATimedOutSourceIsReportedAsTimeoutNotUnavailable() async throws {
        let ok = FakeProvider(id: mac, events: events([result("Users/x/报告.pdf")]))
        let slow = FakeProvider(id: work).hang()
        defer { slow.releaseHang() }
        let run = await run(LocateExecutor(timing: timing(budget: 0.3)), snapshot([ok, slow]))

        let body = try payload(run.outcome)
        XCTAssertEqual(body["warnings"] as? [String], ["timeout:\(work)"])
        XCTAssertEqual((body["results"] as? [Any])?.count, 1, "已完成的来源不许被慢来源拖死")
    }

    func testAnOverBudgetSourceIsCancelled() async throws {
        let slow = FakeProvider(id: work).hang()
        defer { slow.releaseHang() }
        let ok = FakeProvider(id: mac, events: events([]))
        _ = await run(LocateExecutor(timing: timing(budget: 0.2)), snapshot([ok, slow]))
        XCTAssertEqual(slow.cancelled.count, 1, "超预算的搜索没有停掉")
    }

    func testDeniedSourcesComeFromTheScopeVerbatim() async throws {
        let provider = FakeProvider(id: mac, events: events([result("Users/x/报告.pdf")]))
        let run = await run(LocateExecutor(timing: timing()),
                            snapshot([provider], allowed: [mac], denied: [archive]))

        let body = try payload(run.outcome)
        XCTAssertEqual(body["warnings"] as? [String], ["source_denied:\(archive)"])
        XCTAssertEqual(provider.searchCount, 1, "已授权来源应当真的搜一次")
    }

    func testThePublicErrorCodesAreExactlyTheFrozenSix() {
        XCTAssertEqual(Set(LocateFailureCode.allCases.map(\.rawValue)),
                       ["auth_required", "source_denied", "timeout",
                        "source_unavailable", "invalid_argument", "internal_error"])

        XCTAssertEqual(LocateExecutor.failureCode(for: SourceCollector.Snapshot(
                           rows: [], state: .cancelled, resultsIncomplete: false, timedOut: false)),
                       .internalError)
    }

    func testASingleTimedOutSourceKeepsItsOwnCode() async {
        let slow = FakeProvider(id: work).hang()
        defer { slow.releaseHang() }
        let run = await run(LocateExecutor(timing: timing(budget: 0.2)), snapshot([slow]))
        XCTAssertEqual(run.outcome,
                       .failure(code: "timeout", message: LocateFailureCode.timeout.message))
    }

    func testAuthRequiredWinsOverUnavailable() async {
        let auth = FakeProvider(id: work, events: events([], state: .needsAuth))
        let dead = FakeProvider(id: archive, events: events([], state: .failed))
        let run = await run(LocateExecutor(timing: timing()), snapshot([auth, dead]))
        XCTAssertEqual(run.outcome,
                       .failure(code: "auth_required",
                                message: LocateFailureCode.authRequired.message))
    }

    func testTimeoutOutranksUnavailableWhenEverythingFails() async {
        let slow = FakeProvider(id: work).hang()
        defer { slow.releaseHang() }
        let dead = FakeProvider(id: archive, events: events([], state: .failed))
        let run = await run(LocateExecutor(timing: timing(budget: 0.2)), snapshot([slow, dead]))
        XCTAssertEqual(run.outcome,
                       .failure(code: "timeout", message: LocateFailureCode.timeout.message))
    }

    func testABlockedSourceIsAnArgumentProblemNotAnOutage() async {
        let blocked = FakeProvider(id: work, events: events([], state: .blocked))
        let run = await run(LocateExecutor(timing: timing()), snapshot([blocked]))
        XCTAssertEqual(run.outcome,
                       .failure(code: "invalid_argument",
                                message: LocateFailureCode.invalidArgument.message))
    }

    func testACancelledSearchIsNeverAnEmptySuccess() async {
        let cancelled = FakeProvider(id: work, events: events([], state: .cancelled))
        let run = await run(LocateExecutor(timing: timing()), snapshot([cancelled]))
        XCTAssertEqual(run.outcome,
                       .failure(code: "internal_error",
                                message: LocateFailureCode.internalError.message))
    }

    func testAnEmptyButCompletedSearchIsASuccess() async throws {
        let provider = FakeProvider(id: work, events: events([]))
        let run = await run(LocateExecutor(timing: timing()), snapshot([provider]))
        let body = try payload(run.outcome)
        XCTAssertEqual((body["results"] as? [Any])?.count, 0)
        XCTAssertEqual(body["truncated"] as? Bool, false)
        XCTAssertEqual(body["warnings"] as? [String], [])
    }

    func testASourceWithoutAProviderFailsInsteadOfSubstitutingAnother() async {
        let inScope = "src_nas_gone"
        let scope = AuthorizationScope(granting: .allow(sources: [inScope], warnings: []))!
        let snapshot = AuthorizedSourceSnapshot(
            scope: scope,
            registry: [AuthoritySource(id: inScope, name: "Gone", execution: nil)])
        let run = await run(LocateExecutor(timing: timing()), snapshot)

        XCTAssertEqual(run.outcome,
                       .failure(code: "source_unavailable",
                                message: LocateFailureCode.sourceUnavailable.message))
    }

    func testTheExecutorUsesOnlyTheProvidersInTheSnapshot() async throws {
        let authorized = FakeProvider(id: mac, events: events([result("Users/x/报告.pdf")]))
        let unlisted = FakeProvider(id: work, events: events([result("共享/报告.pdf")]))
        let run = await run(LocateExecutor(timing: timing()),
                            snapshot([authorized, unlisted], allowed: [mac]))

        XCTAssertEqual(unlisted.searchCount, 0, "未授权的 provider 被搜了")
        XCTAssertEqual(authorized.searchCount, 1)
        let body = try payload(run.outcome)
        XCTAssertEqual((body["results"] as? [Any])?.count, 1)
        XCTAssertEqual((body["results"] as? [[String: Any]])?.first?["source_id"] as? String, mac)
    }

    func testTwoMCPRequestsOnTheSameSourceQueueRatherThanCancel() async throws {
        let provider = FakeProvider(id: work, events: events([result("共享/报告.pdf")]))
        let scheduler = SearchScheduler(providers: [provider])
        let snapshot = self.snapshot([provider], scheduler: scheduler)
        let executor = LocateExecutor(timing: timing())

        async let first = executor.run(query: "报告", kind: nil, modifiedAfter: nil,
                                       application: LimitApplication(applied: 5, wasClamped: false),
                                       snapshot: snapshot, owner: .mcp(sessionID: "a"))
        async let second = executor.run(query: "报告", kind: nil, modifiedAfter: nil,
                                        application: LimitApplication(applied: 5, wasClamped: false),
                                        snapshot: snapshot, owner: .mcp(sessionID: "b"))
        let (one, two) = await (first, second)

        guard case .success = one.outcome, case .success = two.outcome else {
            return XCTFail("两个会话的请求应当都成功：\(one.outcome) / \(two.outcome)")
        }
        XCTAssertEqual(scheduler.rejectedCancelCount, 0, "发生了跨 owner 的取消")
        XCTAssertEqual(provider.maxConcurrent, 1, "同一来源同时跑了两个查询")
        XCTAssertEqual(Set(provider.owners), [.mcp(sessionID: "a"), .mcp(sessionID: "b")],
                       "两次请求必须是两个不同的 owner")
    }

    func testTwoSequentialRequestsFromOneSessionBothSurvive() async throws {
        let provider = FakeProvider(id: work, events: events([result("共享/报告.pdf")]))
        let scheduler = SearchScheduler(providers: [provider])
        let snapshot = self.snapshot([provider], scheduler: scheduler)
        let executor = LocateExecutor(timing: timing())

        let one = await executor.run(query: "报告", kind: nil, modifiedAfter: nil,
                                     application: LimitApplication(applied: 5, wasClamped: false),
                                     snapshot: snapshot, owner: .mcp(sessionID: "a"))
        let two = await executor.run(query: "报告", kind: nil, modifiedAfter: nil,
                                     application: LimitApplication(applied: 5, wasClamped: false),
                                     snapshot: snapshot, owner: .mcp(sessionID: "a"))
        guard case .success = one.outcome, case .success = two.outcome else {
            return XCTFail("同会话的两次请求都被取代了")
        }
        XCTAssertEqual(provider.cancelled.count, 0)
    }

    func testTwoConcurrentRequestsFromOneSessionDoNotCancelEachOther() async throws {
        let provider = FakeProvider(id: work, events: events([result("共享/报告.pdf")]))
        let scheduler = SearchScheduler(providers: [provider])
        let snapshot = self.snapshot([provider], scheduler: scheduler)
        let executor = LocateExecutor(timing: timing())
        let owner = SearchOwner.mcp(sessionID: "a")

        async let first = executor.run(query: "报告", kind: nil, modifiedAfter: nil,
                                       application: LimitApplication(applied: 5, wasClamped: false),
                                       snapshot: snapshot, owner: owner)
        async let second = executor.run(query: "报告", kind: nil, modifiedAfter: nil,
                                        application: LimitApplication(applied: 5, wasClamped: false),
                                        snapshot: snapshot, owner: owner)
        let (one, two) = await (first, second)

        guard case .success = one.outcome, case .success = two.outcome else {
            return XCTFail("同会话的并发请求互相取代了：\(one.outcome) / \(two.outcome)")
        }
        XCTAssertEqual(provider.cancelled.count, 0, "同会话的两个请求互相取消了")
    }

    func testMCPExecutionNeverCancelsTheGUIsRunningQuery() async {

        let provider = FakeProvider(id: work, events: events([result("共享/报告.pdf")])).hang()
        defer { provider.releaseHang() }
        let scheduler = SearchScheduler(providers: [provider])
        let snapshot = self.snapshot([provider], scheduler: scheduler)

        let gui = UUID()
        scheduler.submit(text: "gui", queryID: gui, owner: .ui, supersedePrevious: true) { _ in }
        XCTAssertEqual(scheduler.runningQuery(sourceID: work), gui, "GUI 那条应当占着槽位")

        let run = await run(LocateExecutor(timing: timing(budget: 0.3)), snapshot,
                            owner: .mcp(sessionID: "x"))

        XCTAssertEqual(run.report.queries, 1, "MCP 那条根本没提交给调度器")
        XCTAssertEqual(provider.searchCount, 1, "MCP 那条排在 GUI 后面，不该开跑")
        XCTAssertFalse(provider.cancelled.contains(gui), "MCP 把 GUI 正在跑的那条取消了")
        XCTAssertEqual(scheduler.runningQuery(sourceID: work), gui, "GUI 那条被从槽位上挤掉了")
        XCTAssertEqual(scheduler.rejectedCancelCount, 0)
    }

    func testKindFilteringHappensBeforeTheWindow() async throws {
        var rows = (1...20).map { result("归档/报告-\($0).pdf", name: "报告-\($0)") }
        rows.append(result("归档/报告文件夹", kind: "directory"))
        let provider = FakeProvider(id: work, events: events(rows))
        let run = await run(LocateExecutor(timing: timing()), snapshot([provider]),
                            kind: .file, limit: 20)

        XCTAssertEqual(run.report.droppedKind, 1)
        XCTAssertEqual(run.report.candidates, 20)
        XCTAssertEqual(try payload(run.outcome)["truncated"] as? Bool, false)
    }

    func testModifiedAfterDropsUndatedRows() async throws {
        let provider = FakeProvider(id: work, events: events([
            result("a/报告-新.pdf", modified: now.addingTimeInterval(-3600)),
            result("a/报告-老.pdf", modified: now.addingTimeInterval(-86_400 * 400)),
            result("a/报告-无时间.pdf", modified: nil),
        ]))
        let run = await run(LocateExecutor(timing: timing()), snapshot([provider]),
                            modifiedAfter: now.addingTimeInterval(-86_400))

        XCTAssertEqual(names(try payload(run.outcome)), ["报告-新.pdf"])
        XCTAssertEqual(run.report.droppedDate, 2)
    }

    func testEscapingPathsAreDroppedNotRepaired() async throws {
        let provider = FakeProvider(id: work, events: events([
            result("../../etc/passwd", name: "报告-越界"),
            result("/共享/报告.pdf", name: "报告-正常"),
        ]))
        let run = await run(LocateExecutor(timing: timing()), snapshot([provider]))

        XCTAssertEqual(paths(try payload(run.outcome)), ["共享/报告.pdf"], "越界路径被钳到了根上")
        XCTAssertEqual(run.report.droppedUnsafePath, 1)
        XCTAssertEqual(run.report.candidates, 1)
    }

    func testTheLocalSourceRootIsTheWholeMac() async throws {
        let provider = FakeProvider(id: mac, events: events([result("/Applications/预览.app")]))
        let run = await run(LocateExecutor(timing: timing()), snapshot([provider]))
        XCTAssertEqual(paths(try payload(run.outcome)), ["Applications/预览.app"])
    }

    func testTheSourceIDComesFromTheSnapshotNotFromTheRow() async throws {
        var row = result("共享/报告.pdf")
        row.sourceID = "src_forged"
        let provider = FakeProvider(id: work, events: events([row]))
        let run = await run(LocateExecutor(timing: timing()), snapshot([provider]))

        let body = try payload(run.outcome)
        XCTAssertEqual((body["results"] as? [[String: Any]])?.first?["source_id"] as? String, work)
    }

    func testDuplicateRowsForOnePathAreMerged() async throws {
        let provider = FakeProvider(id: work, events: events([
            result("共享/报告.pdf"), result("共享/报告.pdf"),
        ]))
        let run = await run(LocateExecutor(timing: timing()), snapshot([provider]))
        XCTAssertEqual(run.report.candidates, 1)
        XCTAssertEqual(run.report.mergedDuplicates, 1)
    }

    func testASharperNameMatchOutranksAFresherFile() async throws {
        let provider = FakeProvider(id: work, events: events([
            result("共享/报告草稿.pdf", name: "报告草稿", modified: now.addingTimeInterval(-86_400 * 300)),
            result("共享/季度报告.pdf", name: "季度报告", modified: now.addingTimeInterval(-60)),
        ]))
        let run = await run(LocateExecutor(timing: timing()), snapshot([provider]), query: "报告")
        XCTAssertEqual(names(try payload(run.outcome)), ["报告草稿", "季度报告"])
    }

    func testNoHistoryReasonsAreInvented() async throws {
        let provider = FakeProvider(id: work,
                                    events: events([result("共享/报告.pdf", modified: now)]))
        let run = await run(LocateExecutor(timing: timing()), snapshot([provider]))
        let body = try payload(run.outcome)
        let reasons = (body["results"] as? [[String: Any]])?.first?["reasons"] as? [String]
        XCTAssertEqual(reasons, ["name-match", "recently-modified"])
    }

    func testAnOldFileDoesNotClaimToBeRecentlyModified() async throws {
        let provider = FakeProvider(id: work,
                                    events: events([result("共享/报告.pdf",
                                                           modified: now.addingTimeInterval(-86_400 * 900))]))
        let run = await run(LocateExecutor(timing: timing()), snapshot([provider]))
        let body = try payload(run.outcome)
        let hit = (body["results"] as? [[String: Any]])?.first
        XCTAssertEqual(hit?["reasons"] as? [String], ["name-match"])
    }

    func testTiesAreBrokenByPathSoTheOrderIsReproducible() async throws {
        let rows = ["共享/报告-b.pdf", "共享/报告-a.pdf", "共享/报告-c.pdf"]
        let forward = FakeProvider(id: work, events: events(rows.map { result($0) }))
        let backward = FakeProvider(id: work, events: events(rows.reversed().map { result($0) }))

        let one = try payload(await run(LocateExecutor(timing: timing()),
                                        snapshot([forward])).outcome)
        let two = try payload(await run(LocateExecutor(timing: timing()),
                                        snapshot([backward])).outcome)
        XCTAssertEqual(paths(one), ["共享/报告-a.pdf", "共享/报告-b.pdf", "共享/报告-c.pdf"])
        XCTAssertEqual(paths(one), paths(two), "同一批结果换个到达顺序就变了")
    }

    func testScoresStayInRangeAndThePayloadIsStable() async throws {
        let rows = [result("共享/报告.pdf", modified: now),
                    result("共享/其它.pdf", modified: now.addingTimeInterval(-86_400 * 40))]
        let provider = FakeProvider(id: work, events: events(rows))
        let executor = LocateExecutor(timing: timing())
        let snapshot = self.snapshot([provider])

        let one = await run(executor, snapshot)
        let two = await run(executor, snapshot)
        guard case .success(let first) = one.outcome, case .success(let second) = two.outcome else {
            return XCTFail("应当成功")
        }
        XCTAssertEqual(first, second, "同一输入两次产出不同串")

        let body = try payload(one.outcome)
        let scores = (body["results"] as? [[String: Any]])?.compactMap { $0["score"] as? Double }
        XCTAssertEqual(scores?.count, 2)
        for score in scores ?? [] {
            XCTAssertTrue((0...1).contains(score), "分数越界：\(score)")
        }
    }

    func testFailureMessagesGiveAnActionAndNeverInviteAShellFallback() {
        let unavailable = LocateFailureCode.sourceUnavailable.message
        XCTAssertTrue(unavailable.contains("open FlashFind"))
        XCTAssertTrue(unavailable.contains("connected and signed in"))
        XCTAssertTrue(unavailable.contains("Do not scan the filesystem"))
        XCTAssertFalse(unavailable.lowercased().contains("try a different source"))

        XCTAssertTrue(LocateFailureCode.authRequired.message.contains("sign in"))
        XCTAssertTrue(LocateFailureCode.timeout.message.contains("Retry once"))
        XCTAssertTrue(LocateFailureCode.invalidArgument.message.contains("shorten it"))

        for code in LocateFailureCode.allCases {
            XCTAssertGreaterThan(code.message.count, 40,
                                 "\(code.rawValue) 的文案没有排查动作")
        }
    }
}
