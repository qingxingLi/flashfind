import XCTest
@testable import FlashFindCore
import CSQLite

@MainActor
final class RecentExecutionTests: XCTestCase {

    private let mac = "local_mac"
    private let work = "src_nas_work"
    private let archive = "src_nas_archive"

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeSink(_ history: HistoryStore) -> HistorySink {
        HistorySink(store: history, context: HistoryContext(sessionID: "sess-A", agentID: "tests/1"))
    }

    private var scratch: URL!

    override func setUpWithError() throws {
        scratch = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("ff2-recent-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: scratch)
    }

    final class Fake: SearchProvider, PathMetadataProviding, @unchecked Sendable {

        let source: SearchSource
        private let rows: [String: [SearchResult]]
        private let fallback: MetadataOutcome

        private(set) var asked: [String] = []

        init(id: String,
             rows: [String: [SearchResult]] = [:],
             fallback: MetadataOutcome = .notFound) {
            self.source = SearchSource(id: id, name: id, type: .nas, displayName: id)
            self.rows = rows
            self.fallback = fallback
        }

        func metadata(canonicalRelativePath: String) async -> MetadataOutcome {
            asked.append(canonicalRelativePath)
            return fallback
        }

        func search(_ text: String, queryID: UUID,
                    emit: @escaping @MainActor (ProviderEvent) -> Void) async {
            emit(ProviderEvent(queryID: queryID, sourceID: source.id, state: .searching))
            emit(ProviderEvent(queryID: queryID, sourceID: source.id,
                               results: rows[text] ?? [], state: .completed))
        }

        func cancel(queryID: UUID) {}
    }

    private func row(_ path: String, kind: String = "file") -> SearchResult {
        SearchResult(id: path,
                     name: (path as NSString).lastPathComponent,
                     relativePath: path,
                     sourceID: nil,
                     sourceName: "",
                     kind: kind,
                     size: 1,
                     localURL: nil)
    }

    private func snapshot(ids: [String], providers: [any SearchProvider]) -> AuthorizedSourceSnapshot {
        let shared = SearchScheduler(providers: providers)
        var byID: [String: any SearchProvider] = [:]
        for provider in providers { byID[provider.source.id] = provider }
        let registry = ids.map { id -> AuthoritySource in
            var handle: SourceExecutionHandle?
            if let provider = byID[id] {
                handle = SourceExecutionHandle(provider: provider, scheduler: shared)
            }
            return AuthoritySource(id: id, name: "Source \(id)", execution: handle)
        }
        let scope = AuthorizationScope(granting: .allow(sources: ids, warnings: []))!
        return AuthorizedSourceSnapshot(scope: scope, registry: registry)
    }

    private func application(_ applied: Int) -> LimitApplication {
        LimitApplication(applied: applied, wasClamped: false)
    }

    private func makeHistory() throws -> HistoryStore {
        try HistoryStore(url: scratch.appendingPathComponent("ai-history.sqlite"))
    }

    private func makeReferences() throws -> FileReferenceStore {
        try FileReferenceStore(url: scratch.appendingPathComponent("ai-file-reference.sqlite"))
    }

    private func locate(_ query: String,
                        in providers: [any SearchProvider],
                        ids: [String],
                        limit: Int,
                        history: HistorySink?,
                        references: FileReferenceStore?) async -> ToolOutcome {
        let executor = LocateExecutor(timing: LocateExecutor.Timing(now: { self.now }),
                                      referenceStore: references)
        let run = await executor.run(query: query,
                                     kind: nil,
                                     modifiedAfter: nil,
                                     application: application(limit),
                                     snapshot: snapshot(ids: ids, providers: providers),
                                     owner: .mcp(sessionID: "recent-tests"),
                                     history: history)
        return run.outcome
    }

    private func ids(in outcome: ToolOutcome) throws -> [String] {
        guard case .success(let json) = outcome else {
            XCTFail("不是成功结果：\(outcome)")
            throw Failure()
        }
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let results = try XCTUnwrap(payload["results"] as? [[String: Any]])
        return try results.map { try XCTUnwrap($0["file_id"] as? String) }
    }

    private func code(of outcome: ToolOutcome) -> String? {
        guard case .failure(let code, _) = outcome else { return nil }
        return code
    }

    private struct Failure: Error {}

    private final class Holder: @unchecked Sendable {
        var settings: AIAccessSettings
        var sources: [AuthoritySource]
        init(settings: AIAccessSettings, sources: [AuthoritySource]) {
            self.settings = settings
            self.sources = sources
        }
    }

    private func sources(_ ids: [String]) -> [AuthoritySource] {
        ids.map { AuthoritySource(id: $0, name: "Source \($0)") }
    }

    private func job(_ op: AuthorityWire.Operation,
                     _ arguments: [String: AuthorityWire.Value] = [:]) -> AuthorityJob {
        AuthorityJob(id: UUID().uuidString, op: op, arguments: arguments)
    }

    private static func dictionary(of outcome: ToolOutcome) throws -> [String: Any] {
        guard case .success(let json) = outcome else {
            XCTFail("不是成功结果：\(outcome)")
            throw Failure()
        }
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    }

    func testLocatedCoversOnlyTheReturnedWindow() async throws {
        let history = try makeHistory()
        defer { history.close() }
        let references = try makeReferences()
        defer { references.close() }

        let paths = (0..<6).map { "共享/文件\($0).pdf" }
        let provider = Fake(id: work, rows: ["预算": paths.map { row("/" + $0) }])
        let sink = makeSink(history)

        let outcome = await locate("预算", in: [provider], ids: [work], limit: 3,
                                   history: sink, references: references)
        let returned = try ids(in: outcome)
        XCTAssertEqual(returned.count, 3, "只该返回 3 条：\(outcome)")

        let events = try history.recent(limit: 100)
        XCTAssertEqual(events.count, 3, "窗口外的候选不该记 located：\(events.count)")
        let expectedPaths = try returned.compactMap { id -> String? in
            try references.lookup(XCTUnwrap(FileID.parse(id)))?.canonicalRelativePath
        }
        XCTAssertEqual(Set(events.map(\.lastKnownRelativePath)), Set(expectedPaths))
    }

    func testRepeatedLocateInOneSessionRecordsLocatedOnce() async throws {
        let history = try makeHistory()
        defer { history.close() }
        let references = try makeReferences()
        defer { references.close() }

        let provider = Fake(id: work, rows: ["预算": [row("/共享/预算.xlsx")]])
        let sink = makeSink(history)

        _ = await locate("预算", in: [provider], ids: [work], limit: 5,
                         history: sink, references: references)
        _ = await locate("预算", in: [provider], ids: [work], limit: 5,
                         history: sink, references: references)

        XCTAssertEqual(try history.count(), 1, "同 session 同文件只该记一次")
        XCTAssertNil(sink.lastFailure, "幂等写入不该被当成失败：\(sink.lastFailure ?? "")")
    }

    func testGetMetadataRecordsEverySuccessfulCall() async throws {
        let history = try makeHistory()
        defer { history.close() }
        let references = try makeReferences()
        defer { references.close() }

        let path = "/共享/预算.xlsx"
        let provider = Fake(id: work, rows: ["预算": [row(path)]],
                            fallback: .found(PathMetadata(name: "预算.xlsx", kind: .file,
                                                           sizeBytes: 4096, modified: nil)))
        let sink = makeSink(history)

        let first = await locate("预算", in: [provider], ids: [work], limit: 5,
                                 history: sink, references: references)
        let fileID = try XCTUnwrap(try ids(in: first).first.flatMap { FileID.parse($0) })

        for _ in 0..<2 {
            let outcome = await MetadataExecutor(store: references)
                .run(fileID: fileID, snapshot: snapshot(ids: [work], providers: [provider]),
                     history: sink).outcome
            XCTAssertNil(code(of: outcome), "get_metadata 不该失败：\(outcome)")
        }

        let events = try history.recent(limit: 100)
        XCTAssertEqual(events.filter { $0.action == .metadata }.count, 2)
        XCTAssertEqual(events.filter { $0.action == .located }.count, 1)
    }

    func testLocateStillSucceedsWhenHistoryCannotBeWritten() async throws {
        let history = try makeHistory()
        let references = try makeReferences()
        defer { references.close() }

        history.close()

        let provider = Fake(id: work, rows: ["预算": [row("/共享/预算.xlsx")]])
        let sink = makeSink(history)
        let outcome = await locate("预算", in: [provider], ids: [work], limit: 5,
                                   history: sink, references: references)

        XCTAssertNil(code(of: outcome), "历史写不进去不该让搜索失败：\(outcome)")
        XCTAssertEqual(try ids(in: outcome).count, 1, "结果照常返回：\(outcome)")
        XCTAssertNotNil(sink.lastFailure, "故障必须记进诊断，不能静默吞掉")
    }

    func testGetMetadataStillSucceedsWhenHistoryCannotBeWritten() async throws {
        let history = try makeHistory()
        let references = try makeReferences()
        defer { references.close() }

        let path = "共享/预算.xlsx"

        let provider = Fake(id: work,
                            rows: ["预算": [row("/" + path)]],
                            fallback: .found(PathMetadata(name: "预算.xlsx", kind: .file,
                                                          sizeBytes: 4096, modified: nil)))
        _ = await locate("预算", in: [provider], ids: [work], limit: 5,
                         history: makeSink(history),
                         references: references)
        let fileID = try FileID.make(sourceID: work, canonicalRelativePath: path)

        history.close()

        let sink = makeSink(history)
        let outcome = await MetadataExecutor(store: references)
            .run(fileID: fileID, snapshot: snapshot(ids: [work], providers: [provider]),
                 history: sink).outcome

        let payload = try Self.dictionary(of: outcome)
        XCTAssertEqual(payload["size_bytes"] as? Int, 4096, "元数据照常返回：\(outcome)")
        XCTAssertNotNil(sink.lastFailure, "故障必须记进诊断")
    }

    func testRecentReturnsAnEmptyListWhenNothingHasBeenSeen() async throws {
        let history = try makeHistory()
        defer { history.close() }
        let references = try makeReferences()
        defer { references.close() }

        let run = RecentExecutor.run(withinDays: nil,
                                     application: application(5),
                                     snapshot: snapshot(ids: [work], providers: [Fake(id: work)]),
                                     history: history,
                                     references: references,
                                     now: now)

        XCTAssertNil(code(of: run.outcome))
        XCTAssertTrue(try ids(in: run.outcome).isEmpty)
        XCTAssertFalse(run.report.historyUnavailable, "库是装上的，只是没数据")
    }

    func testRecentReturnsWhatLocateJustReturned() async throws {
        let history = try makeHistory()
        defer { history.close() }
        let references = try makeReferences()
        defer { references.close() }

        let provider = Fake(id: work, rows: ["预算": [row("/共享/预算.xlsx")]])
        let sink = makeSink(history)
        let located = try ids(in: await locate("预算", in: [provider], ids: [work], limit: 5,
                                               history: sink, references: references))

        let run = RecentExecutor.run(withinDays: nil,
                                     application: application(5),
                                     snapshot: snapshot(ids: [work], providers: [provider]),
                                     history: history,
                                     references: references,
                                     now: now)
        XCTAssertEqual(try ids(in: run.outcome), located, "recent 该返回刚才 locate 的同一条")
        XCTAssertEqual(run.report.returned, 1)
    }

    func testRecentDropsSourcesThatAreNoLongerAuthorized() async throws {
        let history = try makeHistory()
        defer { history.close() }
        let references = try makeReferences()
        defer { references.close() }

        let provider = Fake(id: work, rows: ["预算": [row("/共享/预算.xlsx")]])
        let sink = makeSink(history)
        _ = await locate("预算", in: [provider], ids: [work], limit: 5,
                         history: sink, references: references)

        let archivePath = "归档/旧预算.xlsx"
        let archiveID = try FileID.make(sourceID: archive, canonicalRelativePath: archivePath)
        try references.register(FileReference(fileID: archiveID, sourceID: archive,
                                               canonicalRelativePath: archivePath))
        try history.recordLocated(AccessEvent(sessionID: "sess-A", agentID: "tests/1",
                                              fileID: archiveID, sourceID: archive,
                                              action: .located, timestamp: now,
                                              lastKnownRelativePath: archivePath))

        let run = RecentExecutor.run(withinDays: nil,
                                     application: application(5),
                                     snapshot: snapshot(ids: [work], providers: [provider]),
                                     history: history,
                                     references: references,
                                     now: now)
        let returned = try ids(in: run.outcome)
        XCTAssertEqual(returned.count, 1, "撤销的来源必须立刻消失：\(returned)")
        XCTAssertTrue(try references.lookup(archiveID) != nil, "映射表还在（撤销 ≠ 清库）")
    }

    func testRecentIsDisabledWhenTheMasterSwitchIsOff() async throws {
        let holder = Holder(settings: AIAccessSettings(isEnabled: false, allowedSources: []),
                            sources: sources([work]))
        let service = RoutingAuthorityService(settings: { holder.settings },
                                              sources: { holder.sources })
        let outcome = await service.handle(job(.recent, [:]))
        XCTAssertEqual(code(of: outcome), "mcp_disabled")
    }

    func testSourceIDsTightenRecentAndNeverWiden() async throws {
        let history = try makeHistory()
        defer { history.close() }
        let references = try makeReferences()
        defer { references.close() }

        let workPath = "共享/预算.xlsx"
        let archivePath = "归档/旧预算.xlsx"
        let workID = try FileID.make(sourceID: work, canonicalRelativePath: workPath)
        let archiveID = try FileID.make(sourceID: archive, canonicalRelativePath: archivePath)
        try references.registerAll([
            FileReference(fileID: workID, sourceID: work, canonicalRelativePath: workPath),
            FileReference(fileID: archiveID, sourceID: archive, canonicalRelativePath: archivePath)
        ])
        try history.recordLocatedAll([
            AccessEvent(sessionID: "sess-A", agentID: "tests/1", fileID: workID,
                        sourceID: work, action: .located, timestamp: now,
                        lastKnownRelativePath: workPath),
            AccessEvent(sessionID: "sess-A", agentID: "tests/1", fileID: archiveID,
                        sourceID: archive, action: .located, timestamp: now,
                        lastKnownRelativePath: archivePath)
        ])

        let both = RecentExecutor.run(withinDays: nil,
                                      application: application(5),
                                      snapshot: snapshot(ids: [work, archive],
                                                               providers: [Fake(id: work), Fake(id: archive)]),
                                      history: history,
                                      references: references,
                                      now: now)
        XCTAssertEqual(try ids(in: both.outcome).count, 2, "不点名时两个来源都在：\(both.outcome)")

        let tightened = RecentExecutor.run(withinDays: nil,
                                           application: application(5),
                                           snapshot: snapshot(ids: [archive],
                                                                    providers: [Fake(id: archive)]),
                                           history: history,
                                           references: references,
                                           now: now)
        XCTAssertEqual(try ids(in: tightened.outcome).count, 1, "点名后只该出那一个：\(tightened.outcome)")
    }

    func testClearingHistoryEmptiesRecentButKeepsFileIdsResolvable() async throws {
        let history = try makeHistory()
        defer { history.close() }
        let references = try makeReferences()
        defer { references.close() }

        let path = "共享/预算.xlsx"
        let provider = Fake(id: work,
                            rows: ["预算": [row("/" + path)]],
                            fallback: .found(PathMetadata(name: "预算.xlsx", kind: .file,
                                                          sizeBytes: 4096, modified: nil)))
        _ = await locate("预算", in: [provider], ids: [work], limit: 5,
                         history: makeSink(history),
                         references: references)
        let fileID = try FileID.make(sourceID: work, canonicalRelativePath: path)

        try history.clear()

        let afterClear = RecentExecutor.run(withinDays: nil,
                                            application: application(5),
                                            snapshot: snapshot(ids: [work], providers: [provider]),
                                    history: history,
                                    references: references,
                                    now: now)
        XCTAssertTrue(try ids(in: afterClear.outcome).isEmpty, "清空后 recent 必须为空")

        let metadata = await MetadataExecutor(store: references)
            .run(fileID: fileID, snapshot: snapshot(ids: [work], providers: [provider])).outcome
        XCTAssertNil(code(of: metadata), "清空历史不该让已有 file_id 失效：\(metadata)")
    }

    func testTheSchemaCarriesNoQueryPromptOrAbsolutePath() {
        let banned = ["query", "query_hash", "prompt", "content", "absolute_path",
                      "password", "secret", "token", "path_root", "volume"]
        let schema = HistoryStore.schemaSQL.lowercased()
        for word in banned {
            XCTAssertFalse(schema.contains(word),
                           "History 库不该有 `\(word)`：\(HistoryStore.schemaSQL)")
        }
    }

    func testTheRecentHitCarriesExactlyFiveFields() async throws {
        let history = try makeHistory()
        defer { history.close() }
        let references = try makeReferences()
        defer { references.close() }

        let provider = Fake(id: work, rows: ["预算": [row("/共享/预算.xlsx")]])
        _ = try ids(in: await locate("预算", in: [provider], ids: [work], limit: 5,
                                     history: makeSink(history),
                                     references: references))

        let run = RecentExecutor.run(withinDays: nil,
                                     application: application(5),
                                     snapshot: snapshot(ids: [work], providers: [provider]),
                                     history: history,
                                     references: references,
                                     now: now)
        let payload = try Self.dictionary(of: run.outcome)
        let results = try XCTUnwrap(payload["results"] as? [[String: Any]])
        XCTAssertEqual(results.count, 1, "先要能取出一条，否则这条断言会假绿：\(run.outcome)")
        XCTAssertEqual(Set(results[0].keys),
                       ["file_id", "source_id", "name", "relative_path", "last_seen"],
                       "recent 的字段闭集变了：\(results[0].keys.sorted())")
    }

    func testRecentCollapsesRepeatedSightingsOfOneFile() async throws {
        let history = try makeHistory()
        defer { history.close() }
        let references = try makeReferences()
        defer { references.close() }

        let path = "共享/预算.xlsx"
        let provider = Fake(id: work, rows: ["预算": [row("/" + path)]],
                            fallback: .found(PathMetadata(name: "预算.xlsx", kind: .file,
                                                          sizeBytes: 4096, modified: nil)))
        let sink = makeSink(history)
        let returned = try ids(in: await locate("预算", in: [provider], ids: [work],
                                                limit: 5, history: sink,
                                                references: references))
        let fileID = try XCTUnwrap(returned.first.flatMap { FileID.parse($0) })
        for _ in 0..<2 {
            _ = await MetadataExecutor(store: references)
                .run(fileID: fileID, snapshot: snapshot(ids: [work], providers: [provider]),
                     history: sink).outcome
        }
        XCTAssertEqual(try history.count(), 3,
                       "库里该有三条事件（一次 located + 两次 metadata 不去重）")

        let run = RecentExecutor.run(withinDays: nil,
                                     application: application(5),
                                     snapshot: snapshot(ids: [work], providers: [provider]),
                                     history: history,
                                     references: references,
                                     now: now)
        XCTAssertEqual(try ids(in: run.outcome).count, 1, "列表要折叠成一条：\(run.outcome)")
    }

    func testOneFileFloodingHistoryDoesNotEvictAnother() async throws {
        let history = try makeHistory()
        defer { history.close() }
        let references = try makeReferences()
        defer { references.close() }

        let provider = Fake(id: work,
                            rows: ["报告": [row("/共享/A-报告.docx"), row("/共享/B-预算.xlsx")]],
                            fallback: .found(PathMetadata(name: "x", kind: .file,
                                                          sizeBytes: 1, modified: nil)))
        let sink = makeSink(history)
        let returned = try ids(in: await locate("报告", in: [provider], ids: [work],
                                                limit: 5, history: sink,
                                                references: references))
        XCTAssertEqual(returned.count, 2)
        let flooded = try XCTUnwrap(FileID.parse(returned[0]))
        let quiet = try XCTUnwrap(FileID.parse(returned[1]))

        for offset in 1...20 {
            _ = await MetadataExecutor(store: references)
                .run(fileID: flooded,
                     snapshot: snapshot(ids: [work], providers: [provider]),
                     history: sink,
                     now: now.addingTimeInterval(Double(offset))).outcome
        }
        XCTAssertEqual(try history.count(), 22, "2 条 located + 20 条 metadata（metadata 不去重）")

        let run = RecentExecutor.run(withinDays: nil,
                                     application: application(2),
                                     snapshot: snapshot(ids: [work], providers: [provider]),
                                     history: history,
                                     references: references,
                                     now: now.addingTimeInterval(30))

        let got = try ids(in: run.outcome)
        XCTAssertEqual(got.count, 2, "另一个文件不能被 20 次重复访问挤掉：\(run.outcome)")
        XCTAssertTrue(got.contains(quiet.value), "较早看过的那个文件必须还在")
        XCTAssertEqual(run.report.truncated, false)
    }

    func testRecentIsEmptyNotAnErrorWhenHistoryIsNotAttached() async throws {
        let references = try makeReferences()
        defer { references.close() }

        let run = RecentExecutor.run(withinDays: nil,
                                     application: application(5),
                                     snapshot: snapshot(ids: [work], providers: [Fake(id: work)]),
                                     history: nil,
                                     references: references,
                                     now: now)

        XCTAssertNil(code(of: run.outcome), "没装 History 不是故障：\(run.outcome)")
        XCTAssertTrue(try ids(in: run.outcome).isEmpty)
        XCTAssertTrue(run.report.historyUnavailable)
        let payload = try Self.dictionary(of: run.outcome)
        XCTAssertEqual(payload["warnings"] as? [String], ["recent_unavailable"])
    }

    func testRecentFailsWhenTheHistoryStoreIsBroken() async throws {
        let history = try makeHistory()
        history.close()
        let references = try makeReferences()
        defer { references.close() }

        let run = RecentExecutor.run(withinDays: nil,
                                     application: application(5),
                                     snapshot: snapshot(ids: [work], providers: [Fake(id: work)]),
                                     history: history,
                                     references: references,
                                     now: now)

        XCTAssertEqual(code(of: run.outcome), "internal_error")
    }

    func testSearchRecordsLocatedForTheHitsItReturns() async throws {
        let history = try makeHistory()
        defer { history.close() }
        let references = try makeReferences()
        defer { references.close() }

        let provider = Fake(id: work, rows: ["预算": [row("/共享/预算.xlsx")]])
        let sink = makeSink(history)
        let executor = LocateExecutor(timing: LocateExecutor.Timing(now: { self.now }),
                                      referenceStore: references)
        let outcome = await executor.runSearch(
            query: "预算",
            application: application(5),
            snapshot: snapshot(ids: [work], providers: [provider]),
            owner: .mcp(sessionID: "recent-tests"),
            history: sink).outcome

        XCTAssertNil(code(of: outcome), "search 不该失败：\(outcome)")
        XCTAssertEqual(try history.recent(limit: 100).map(\.lastKnownRelativePath),
                       ["共享/预算.xlsx"])
    }

    func testLocateManyRecordsLocatedForEveryGroup() async throws {
        let history = try makeHistory()
        defer { history.close() }
        let references = try makeReferences()
        defer { references.close() }

        let provider = Fake(id: work,
                            rows: ["预算": [row("/共享/预算.xlsx")],
                                   "合同": [row("/共享/合同.pdf")]])
        let sink = makeSink(history)
        let executor = LocateExecutor(timing: LocateExecutor.Timing(now: { self.now }),
                                      referenceStore: references)
        let outcome = await executor.runMany(
            queries: ["预算", "合同"],
            application: application(1),
            snapshot: snapshot(ids: [work], providers: [provider]),
            owner: .mcp(sessionID: "recent-tests"),
            history: sink).outcome

        XCTAssertNil(code(of: outcome), "locate_many 不该失败：\(outcome)")
        XCTAssertEqual(Set(try history.recent(limit: 100).map(\.lastKnownRelativePath)),
                       ["共享/预算.xlsx", "共享/合同.pdf"])
    }

    func testRecentSkipsStaleReferencesAndWarns() async throws {
        let history = try makeHistory()
        defer { history.close() }
        let references = try makeReferences()
        defer { references.close() }

        let provider = Fake(id: work)
        let freshPath = "共享/新预算.xlsx"
        let freshID = try FileID.make(sourceID: work, canonicalRelativePath: freshPath)
        try references.register(FileReference(fileID: freshID, sourceID: work,
                                              canonicalRelativePath: freshPath))
        try history.recordLocated(AccessEvent(sessionID: "sess-A", agentID: "tests/1",
                                              fileID: freshID, sourceID: work,
                                              action: .located, timestamp: now,
                                              lastKnownRelativePath: freshPath))

        let stalePath = "共享/被清掉的.pdf"
        let staleID = try FileID.make(sourceID: work, canonicalRelativePath: stalePath)
        try history.recordLocated(AccessEvent(sessionID: "sess-A", agentID: "tests/1",
                                              fileID: staleID, sourceID: work,
                                              action: .located,
                                              timestamp: now.addingTimeInterval(60),
                                              lastKnownRelativePath: stalePath))

        let run = RecentExecutor.run(withinDays: nil,
                                     application: application(5),
                                     snapshot: snapshot(ids: [work], providers: [provider]),
                                     history: history,
                                     references: references,
                                     now: now)
        let returned = try ids(in: run.outcome)
        XCTAssertEqual(returned, [freshID.value], "stale 行要跳过，但不许毁掉整列表")
        XCTAssertTrue(run.report.skipped.contains("stale_file_id:\(staleID.value)"),
                      "跳过必须说清原因：\(run.report.skipped)")
        XCTAssertTrue(try Self.dictionary(of: run.outcome)["warnings"] as? [String]
                      == run.report.skipped, "warnings 要能带回给 Agent")
    }
}
