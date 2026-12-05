import XCTest
@testable import FlashFindCore
import CSQLite

@MainActor
final class GetMetadataExecutionTests: XCTestCase {

    private let mac = "local_mac"
    private let work = "src_nas_work"
    private let archive = "src_nas_archive"

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    final class Fake: SearchProvider, PathMetadataProviding, @unchecked Sendable {

        let source: SearchSource
        private let rows: [String: [SearchResult]]
        private let outcomes: [String: MetadataOutcome]
        private let fallback: MetadataOutcome

        private(set) var asked: [String] = []

        init(id: String,
             rows: [String: [SearchResult]] = [:],
             outcomes: [String: MetadataOutcome] = [:],
             fallback: MetadataOutcome = .notFound) {
            self.source = SearchSource(id: id, name: id, type: .nas, displayName: id)
            self.rows = rows
            self.outcomes = outcomes
            self.fallback = fallback
        }

        func metadata(canonicalRelativePath: String) async -> MetadataOutcome {
            asked.append(canonicalRelativePath)
            return outcomes[canonicalRelativePath] ?? fallback
        }

        func search(_ text: String, queryID: UUID,
                    emit: @escaping @MainActor (ProviderEvent) -> Void) async {
            emit(ProviderEvent(queryID: queryID, sourceID: source.id, state: .searching))
            emit(ProviderEvent(queryID: queryID, sourceID: source.id,
                               results: rows[text] ?? [], state: .completed))
        }

        func cancel(queryID: UUID) {}
    }

    final class Blind: SearchProvider, @unchecked Sendable {
        let source: SearchSource
        init(id: String) { source = SearchSource(id: id, name: id, type: .nas, displayName: id) }
        func search(_ text: String, queryID: UUID,
                    emit: @escaping @MainActor (ProviderEvent) -> Void) async {
            emit(ProviderEvent(queryID: queryID, sourceID: source.id, state: .completed))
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

    private func makeStore() throws -> (FileReferenceStore, URL) {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("ff2-meta-\(UUID().uuidString)", isDirectory: true)
        let url = directory.appendingPathComponent("ai-file-reference.sqlite")
        return (try FileReferenceStore(url: url), url)
    }

    private func body(_ outcome: ToolOutcome) throws -> [String: Any] {
        guard case .success(let json) = outcome else {
            XCTFail("不是成功结果：\(outcome)")
            throw Failure()
        }
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    }

    private func code(of outcome: ToolOutcome) -> String? {
        guard case .failure(let code, _) = outcome else { return nil }
        return code
    }

    private struct Failure: Error {}

    func testLocateRegistersTheIdsItReturns() async throws {
        let (store, _) = try makeStore()
        defer { store.close() }
        let path = "共享/预算.xlsx"
        let provider = Fake(id: work, rows: ["预算": [row("/" + path)]],
                            outcomes: [path: .found(PathMetadata(name: "预算.xlsx", kind: .file,
                                                                 sizeBytes: 4096, modified: nil))])
        let executor = LocateExecutor(timing: LocateExecutor.Timing(now: { self.now }),
                                      referenceStore: store)

        let run = await executor.run(query: "预算",
                                     kind: nil,
                                     modifiedAfter: nil,
                                     application: application(5),
                                     snapshot: snapshot(ids: [work], providers: [provider]),
                                     owner: .mcp(sessionID: "locate"))
        let results = try XCTUnwrap((try body(run.outcome))["results"] as? [[String: Any]])
        let id = try XCTUnwrap(FileID.parse(try XCTUnwrap(results.first?["file_id"] as? String)))

        let outcome = await MetadataExecutor(store: store)
            .run(fileID: id, snapshot: snapshot(ids: [work], providers: [provider])).outcome
        let payload = try body(outcome)
        XCTAssertEqual(payload["size_bytes"] as? Int, 4096, "刚返回的 id 必须查得到：\(outcome)")
    }

    func testAnUnregisteredIdIsNotFoundEvenWhenTheSourceIsFine() async throws {
        let (store, _) = try makeStore()
        defer { store.close() }
        let provider = Fake(id: work, fallback: .found(
            PathMetadata(name: "预算.xlsx", kind: .file, sizeBytes: 1, modified: nil)))
        let id = try FileID.make(sourceID: work, canonicalRelativePath: "共享/预算.xlsx")

        let run = await MetadataExecutor(store: store)
            .run(fileID: id, snapshot: snapshot(ids: [work], providers: [provider]))
        XCTAssertEqual(code(of: run.outcome), MetadataExecutor.FailureCode.fileNotFound.rawValue)
        XCTAssertTrue(provider.asked.isEmpty, "表里没有这条映射时，根本不该去问设备：\(provider.asked)")
    }

    func testSearchRegistersTheIdsItReturns() async throws {
        let (store, _) = try makeStore()
        defer { store.close() }
        let path = "共享/预算.xlsx"
        let provider = Fake(id: work, rows: ["预算": [row("/" + path)]],
                            outcomes: [path: .found(PathMetadata(name: "预算.xlsx", kind: .file,
                                                                 sizeBytes: 7, modified: nil))])
        let executor = LocateExecutor(timing: LocateExecutor.Timing(now: { self.now }),
                                      referenceStore: store)

        let run = await executor.runSearch(query: "预算",
                                           application: application(5),
                                           snapshot: snapshot(ids: [work], providers: [provider]),
                                           owner: .mcp(sessionID: "s"))
        let results = try XCTUnwrap((try body(run.outcome))["results"] as? [[String: Any]])
        let id = try XCTUnwrap(FileID.parse(try XCTUnwrap(results.first?["file_id"] as? String)))

        let payload = try body(await MetadataExecutor(store: store)
            .run(fileID: id, snapshot: snapshot(ids: [work], providers: [provider])).outcome)
        XCTAssertEqual(payload["size_bytes"] as? Int, 7)
    }

    func testLocateManyRegistersEveryGroup() async throws {
        let (store, _) = try makeStore()
        defer { store.close() }
        let a = "共享/甲.pdf"
        let b = "共享/乙.pdf"
        let provider = Fake(id: work,
                            rows: ["甲": [row("/" + a)], "乙": [row("/" + b)]],
                            outcomes: [a: .found(PathMetadata(name: "甲.pdf", kind: .file,
                                                              sizeBytes: 1, modified: nil)),
                                       b: .found(PathMetadata(name: "乙.pdf", kind: .file,
                                                              sizeBytes: 2, modified: nil))],
                            fallback: .notFound)
        let executor = LocateExecutor(timing: LocateExecutor.Timing(now: { self.now }),
                                      referenceStore: store)

        let run = await executor.runMany(queries: ["甲", "乙"],
                                         application: application(3),
                                         snapshot: snapshot(ids: [work], providers: [provider]),
                                         owner: .mcp(sessionID: "s"))
        let groups = try XCTUnwrap((try body(run.outcome))["queries"] as? [[String: Any]])
        var ids: [FileID] = []
        for group in groups {
            let results = try XCTUnwrap(group["results"] as? [[String: Any]])
            for entry in results {
                ids.append(try XCTUnwrap(FileID.parse(try XCTUnwrap(entry["file_id"] as? String))))
            }
        }
        XCTAssertEqual(ids.count, 2)
        for id in ids {
            let payload = try body(await MetadataExecutor(store: store)
                .run(fileID: id, snapshot: snapshot(ids: [work], providers: [provider])).outcome)
            XCTAssertNotNil(payload["size_bytes"] as? Int, "分组里的 id 必须能反查：\(payload)")
        }
    }

    func testAStoreThatCannotWriteFailsTheWholeCall() async throws {
        let (store, url) = try makeStore()
        defer { store.close() }
        let path = "共享/预算.xlsx"

        let id = try FileID.make(sourceID: work, canonicalRelativePath: path)
        try injectRow(url: url, fileID: id, sourceID: archive, path: "别处/预算.xlsx")

        let provider = Fake(id: work, rows: ["预算": [row("/" + path)]])
        let executor = LocateExecutor(timing: LocateExecutor.Timing(now: { self.now }),
                                      referenceStore: store)

        let run = await executor.run(query: "预算",
                                     kind: nil,
                                     modifiedAfter: nil,
                                     application: application(5),
                                     snapshot: snapshot(ids: [work], providers: [provider]),
                                     owner: .mcp(sessionID: "s"))
        XCTAssertEqual(code(of: run.outcome), "internal_error",
                       "写不进去就不许回成功：\(run.outcome)")
    }

    func testLocateManyRegistersEveryGroupInOneTransaction() async throws {
        let (store, url) = try makeStore()
        defer { store.close() }
        let first = "共享/甲.pdf"
        let second = "共享/乙.pdf"

        try injectRow(url: url,
                      fileID: try FileID.make(sourceID: work, canonicalRelativePath: second),
                      sourceID: archive,
                      path: "别处/乙.pdf")

        let provider = Fake(id: work, rows: ["甲": [row("/" + first)], "乙": [row("/" + second)]])
        let executor = LocateExecutor(timing: LocateExecutor.Timing(now: { self.now }),
                                      referenceStore: store)
        let run = await executor.runMany(queries: ["甲", "乙"],
                                         application: application(3),
                                         snapshot: snapshot(ids: [work], providers: [provider]),
                                         owner: .mcp(sessionID: "s"))
        XCTAssertEqual(code(of: run.outcome), "internal_error")

        let firstID = try FileID.make(sourceID: work, canonicalRelativePath: first)
        XCTAssertNil(try store.lookup(firstID), "事务没回滚干净")
        XCTAssertEqual(try store.count(), 1, "只剩注入的那一条")
    }

    func testRevokingTheSourceDeniesTheNextCall() async throws {
        let (store, _) = try makeStore()
        defer { store.close() }
        let path = "归档/旧报告.pdf"
        let id = try FileID.make(sourceID: archive, canonicalRelativePath: path)
        try store.register(FileReference(fileID: id, sourceID: archive, canonicalRelativePath: path))

        let provider = Fake(id: work, fallback: .found(
            PathMetadata(name: "旧报告.pdf", kind: .file, sizeBytes: 1, modified: nil)))
        let run = await MetadataExecutor(store: store)
            .run(fileID: id, snapshot: snapshot(ids: [work], providers: [provider]))

        XCTAssertEqual(code(of: run.outcome), MetadataExecutor.FailureCode.sourceDenied.rawValue)
        XCTAssertEqual(run.reached, .outsideScope)
        XCTAssertTrue(provider.asked.isEmpty, "未授权的来源不该被问到：\(provider.asked)")
    }

    func testRevocationDoesNotEraseTheMapping() async throws {
        let (store, _) = try makeStore()
        defer { store.close() }
        let path = "归档/旧报告.pdf"
        let id = try FileID.make(sourceID: archive, canonicalRelativePath: path)
        try store.register(FileReference(fileID: id, sourceID: archive, canonicalRelativePath: path))

        _ = await MetadataExecutor(store: store).run(
            fileID: id, snapshot: snapshot(ids: [work], providers: [Fake(id: work)]))
        XCTAssertEqual(try store.count(), 1, "撤销不该顺手清掉映射")

        let again = await MetadataExecutor(store: store).run(
            fileID: id, snapshot: snapshot(ids: [archive], providers: [Fake(id: archive, fallback:
                .found(PathMetadata(name: "旧报告.pdf", kind: .file, sizeBytes: 1, modified: nil)))]))
        XCTAssertNil(code(of: again.outcome), "重新授权后原有 id 应当立刻可用：\(again.outcome)")
    }

    func testMcpDisabledBeatsEverything() async throws {
        let (store, _) = try makeStore()
        defer { store.close() }
        let path = "共享/预算.xlsx"
        let id = try FileID.make(sourceID: work, canonicalRelativePath: path)
        try store.register(FileReference(fileID: id, sourceID: work, canonicalRelativePath: path))

        let disabled = RoutingAuthorityService(
            settings: { AIAccessSettings(isEnabled: false, allowedSources: [self.work]) },
            sources: { [AuthoritySource(id: self.work, name: "Work NAS")] },
            referenceStore: store)
        let outcome = await disabled.handle(AuthorityJob(
            id: "job", op: .getMetadata, arguments: ["file_id": .string(id.value)]))

        XCTAssertEqual(code(of: outcome), "mcp_disabled", "关着的 MCP 不能报 file_not_found")

        let provider = Fake(id: work, fallback: .found(
            PathMetadata(name: "预算.xlsx", kind: .file, sizeBytes: 3, modified: nil)))
        let enabled = RoutingAuthorityService(
            settings: { AIAccessSettings(isEnabled: true, allowedSources: [self.work]) },
            sources: {
                let scheduler = await SearchScheduler(providers: [])
                return [AuthoritySource(id: self.work, name: "Work NAS",
                                        execution: SourceExecutionHandle(provider: provider,
                                                                        scheduler: scheduler))]
            },
            referenceStore: store)
        let ok = await enabled.handle(AuthorityJob(
            id: "job2", op: .getMetadata, arguments: ["file_id": .string(id.value)]))
        XCTAssertNil(code(of: ok), "开着的时候应该真的查到：\(ok)")
    }

    func testASourceWithoutAHandleIsUnavailable() async throws {
        let (store, _) = try makeStore()
        defer { store.close() }
        let path = "归档/旧报告.pdf"
        let id = try FileID.make(sourceID: archive, canonicalRelativePath: path)
        try store.register(FileReference(fileID: id, sourceID: archive, canonicalRelativePath: path))

        let run = await MetadataExecutor(store: store).run(
            fileID: id, snapshot: snapshot(ids: [archive], providers: [Fake(id: work)]))
        XCTAssertEqual(code(of: run.outcome), MetadataExecutor.FailureCode.sourceUnavailable.rawValue)
        XCTAssertEqual(run.reached, .noHandle)
    }

    func testAnUnavailableSourceDoesNotBorrowAnotherSourcesHandle() async throws {
        let (store, _) = try makeStore()
        defer { store.close() }
        let path = "归档/旧报告.pdf"
        let id = try FileID.make(sourceID: archive, canonicalRelativePath: path)
        try store.register(FileReference(fileID: id, sourceID: archive, canonicalRelativePath: path))

        let worker = Fake(id: work, fallback: .found(
            PathMetadata(name: "真有这个文件.pdf", kind: .file, sizeBytes: 9, modified: nil)))

        let run = await MetadataExecutor(store: store).run(
            fileID: id, snapshot: snapshot(ids: [archive, work], providers: [worker]))

        XCTAssertEqual(code(of: run.outcome), MetadataExecutor.FailureCode.sourceUnavailable.rawValue)
        XCTAssertTrue(worker.asked.isEmpty, "不许拿别的来源的句柄去问：\(worker.asked)")
    }

    func testAProviderWithoutTheCapabilityIsAnInternalError() async throws {
        let (store, _) = try makeStore()
        defer { store.close() }
        let path = "共享/预算.xlsx"
        let id = try FileID.make(sourceID: work, canonicalRelativePath: path)
        try store.register(FileReference(fileID: id, sourceID: work, canonicalRelativePath: path))

        let run = await MetadataExecutor(store: store).run(
            fileID: id, snapshot: snapshot(ids: [work], providers: [Blind(id: work)]))
        XCTAssertEqual(code(of: run.outcome), MetadataExecutor.FailureCode.internalError.rawValue)
    }

    func testTheStoredPathIsTheOneSentToTheDevice() async throws {
        let (store, _) = try makeStore()
        defer { store.close() }
        let path = "共享/预算 2026.xlsx"
        let id = try FileID.make(sourceID: work, canonicalRelativePath: path)
        try store.register(FileReference(fileID: id, sourceID: work, canonicalRelativePath: path))

        let provider = Fake(id: work, fallback: .notFound)
        _ = await MetadataExecutor(store: store)
            .run(fileID: id, snapshot: snapshot(ids: [work], providers: [provider]))
        XCTAssertEqual(provider.asked, [path])
    }

    func testAnUnknownSizeIsNullNotZero() async throws {
        let (store, _) = try makeStore()
        defer { store.close() }
        let path = "共享/预算.xlsx"
        let id = try FileID.make(sourceID: work, canonicalRelativePath: path)
        try store.register(FileReference(fileID: id, sourceID: work, canonicalRelativePath: path))
        let provider = Fake(id: work, fallback: .found(
            PathMetadata(name: "预算.xlsx", kind: .file, sizeBytes: nil, modified: nil)))

        let payload = try body(await MetadataExecutor(store: store)
            .run(fileID: id, snapshot: snapshot(ids: [work], providers: [provider])).outcome)
        XCTAssertEqual(payload["size_bytes"] as? NSNull, NSNull(), "未知大小必须是 null")
        XCTAssertNil(payload["size_bytes"] as? Int)
    }

    func testAZeroByteFileReportsZeroNotNull() async throws {
        let (store, _) = try makeStore()
        defer { store.close() }
        let path = "共享/空.txt"
        let id = try FileID.make(sourceID: work, canonicalRelativePath: path)
        try store.register(FileReference(fileID: id, sourceID: work, canonicalRelativePath: path))
        let provider = Fake(id: work, fallback: .found(
            PathMetadata(name: "空.txt", kind: .file, sizeBytes: 0, modified: nil)))

        let payload = try body(await MetadataExecutor(store: store)
            .run(fileID: id, snapshot: snapshot(ids: [work], providers: [provider])).outcome)
        XCTAssertEqual(payload["size_bytes"] as? Int, 0)
        XCTAssertNil(payload["size_bytes"] as? NSNull)
    }

    func testModifiedIsWrittenInUtcIso() async throws {
        let (store, _) = try makeStore()
        defer { store.close() }
        let path = "共享/预算.xlsx"
        let id = try FileID.make(sourceID: work, canonicalRelativePath: path)
        try store.register(FileReference(fileID: id, sourceID: work, canonicalRelativePath: path))
        let provider = Fake(id: work, fallback: .found(
            PathMetadata(name: "预算.xlsx", kind: .file, sizeBytes: 1, modified: now)))

        let payload = try body(await MetadataExecutor(store: store)
            .run(fileID: id, snapshot: snapshot(ids: [work], providers: [provider])).outcome)
        XCTAssertEqual(payload["modified"] as? String, MetadataResponse.utcFormatter.string(from: now))
        XCTAssertTrue((payload["modified"] as? String)?.hasSuffix("Z") == true,
                      "必须带 UTC 标记：\(String(describing: payload["modified"]))")
    }

    func testAnUnknownTimeIsNullNotEpoch() async throws {
        let (store, _) = try makeStore()
        defer { store.close() }
        let path = "共享/预算.xlsx"
        let id = try FileID.make(sourceID: work, canonicalRelativePath: path)
        try store.register(FileReference(fileID: id, sourceID: work, canonicalRelativePath: path))
        let provider = Fake(id: work, fallback: .found(
            PathMetadata(name: "预算.xlsx", kind: .file, sizeBytes: 1, modified: nil)))

        let payload = try body(await MetadataExecutor(store: store)
            .run(fileID: id, snapshot: snapshot(ids: [work], providers: [provider])).outcome)
        XCTAssertEqual(payload["modified"] as? NSNull, NSNull())
    }

    func testTheResponseCarriesExactlySevenFields() async throws {
        let (store, _) = try makeStore()
        defer { store.close() }
        let path = "共享/预算.xlsx"
        let id = try FileID.make(sourceID: work, canonicalRelativePath: path)
        try store.register(FileReference(fileID: id, sourceID: work, canonicalRelativePath: path))
        let provider = Fake(id: work, fallback: .found(
            PathMetadata(name: "预算.xlsx", kind: .file, sizeBytes: 1, modified: nil)))

        let payload = try body(await MetadataExecutor(store: store)
            .run(fileID: id, snapshot: snapshot(ids: [work], providers: [provider])).outcome)
        XCTAssertEqual(Set(payload.keys),
                       ["file_id", "source_id", "name", "kind", "relative_path", "size_bytes", "modified"])
        XCTAssertEqual(payload["file_id"] as? String, id.value)
        XCTAssertEqual(payload["source_id"] as? String, work)
        XCTAssertEqual(payload["relative_path"] as? String, path)
        XCTAssertEqual(payload["kind"] as? String, "file")

        XCTAssertNil(payload["absolute_path"])
    }

    func testAFileThatIsGoneIsFileNotFound() async throws {
        let (store, _) = try makeStore()
        defer { store.close() }
        let path = "共享/被删了.pdf"
        let id = try FileID.make(sourceID: work, canonicalRelativePath: path)
        try store.register(FileReference(fileID: id, sourceID: work, canonicalRelativePath: path))

        let run = await MetadataExecutor(store: store).run(
            fileID: id, snapshot: snapshot(ids: [work], providers: [Fake(id: work)]))
        XCTAssertEqual(code(of: run.outcome), MetadataExecutor.FailureCode.fileNotFound.rawValue)
        XCTAssertEqual(run.reached, .lookedUp, "必须真的去问了设备，才能说「不在了」")
    }

    func testAnExpiredSessionIsAuthRequired() async throws {
        let (store, _) = try makeStore()
        defer { store.close() }
        let path = "共享/预算.xlsx"
        let id = try FileID.make(sourceID: work, canonicalRelativePath: path)
        try store.register(FileReference(fileID: id, sourceID: work, canonicalRelativePath: path))

        let run = await MetadataExecutor(store: store).run(
            fileID: id, snapshot: snapshot(ids: [work], providers: [Fake(id: work, fallback: .needsAuth)]))
        XCTAssertEqual(code(of: run.outcome), MetadataExecutor.FailureCode.authRequired.rawValue)
    }

    func testACorruptRowIsAnInternalErrorNotFileNotFound() async throws {
        let (store, url) = try makeStore()
        defer { store.close() }
        let id = try FileID.make(sourceID: work, canonicalRelativePath: "共享/预算.xlsx")
        try injectRow(url: url, fileID: id, sourceID: work, path: "共享/别的.pdf")

        let run = await MetadataExecutor(store: store).run(
            fileID: id, snapshot: snapshot(ids: [work], providers: [Fake(id: work)]))
        XCTAssertEqual(code(of: run.outcome), MetadataExecutor.FailureCode.internalError.rawValue)
    }

    func testAFolderHasNoSize() async throws {
        let (store, _) = try makeStore()
        defer { store.close() }
        let path = "共享/项目"
        let id = try FileID.make(sourceID: work, canonicalRelativePath: path)
        try store.register(FileReference(fileID: id, sourceID: work, canonicalRelativePath: path))
        let provider = Fake(id: work, fallback: .found(
            PathMetadata(name: "项目", kind: .folder, sizeBytes: nil, modified: now)))

        let payload = try body(await MetadataExecutor(store: store)
            .run(fileID: id, snapshot: snapshot(ids: [work], providers: [provider])).outcome)
        XCTAssertEqual(payload["kind"] as? String, "folder")
        XCTAssertEqual(payload["size_bytes"] as? NSNull, NSNull())
    }

    func testTheMappingSurvivesAReopen() async throws {
        let (store, url) = try makeStore()
        let path = "共享/预算.xlsx"
        let id = try FileID.make(sourceID: work, canonicalRelativePath: path)
        try store.register(FileReference(fileID: id, sourceID: work, canonicalRelativePath: path))
        store.close()

        let reopened = try FileReferenceStore(url: url)
        defer { reopened.close() }
        XCTAssertEqual(try reopened.lookup(id),
                       FileReference(fileID: id, sourceID: work, canonicalRelativePath: path))

        let provider = Fake(id: work, fallback: .found(
            PathMetadata(name: "预算.xlsx", kind: .file, sizeBytes: 1, modified: nil)))
        let payload = try body(await MetadataExecutor(store: reopened)
            .run(fileID: id, snapshot: snapshot(ids: [work], providers: [provider])).outcome)
        XCTAssertEqual(payload["size_bytes"] as? Int, 1)
    }

    func testConcurrentReadersAndWritersDoNotLockEachOtherOut() async throws {
        let (store, _) = try makeStore()
        defer { store.close() }

        let ids = try (0..<8).map { index in
            try FileID.make(sourceID: work, canonicalRelativePath: "共享/文件\(index).pdf")
        }

        await withTaskGroup(of: Bool.self) { group in
            for (index, id) in ids.enumerated() {
                group.addTask {
                    let path = "共享/文件\(index).pdf"
                    do {
                        try store.register(FileReference(fileID: id,
                                                         sourceID: "src_nas_work",
                                                         canonicalRelativePath: path))
                        return (try? store.lookup(id)) != nil
                    } catch {
                        return false
                    }
                }
            }
            var succeeded = 0
            for await ok in group where ok { succeeded += 1 }
            XCTAssertEqual(succeeded, ids.count, "并发写读里有失败的：\(succeeded)/\(ids.count)")
        }
        XCTAssertEqual(try store.count(), ids.count)
    }

    private func injectRow(url: URL, fileID: FileID, sourceID: String, path: String) throws {
        var handle: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &handle), SQLITE_OK)
        guard let handle else { return XCTFail("打不开库") }
        defer { sqlite3_close(handle) }
        var statement: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(
            handle,
            "INSERT INTO file_reference(file_id, source_id, canonical_relative_path) VALUES(?,?,?)",
            -1, &statement, nil), SQLITE_OK)
        guard let statement else { return XCTFail("prepare 失败") }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(statement, 1, fileID.value, -1, transient)
        sqlite3_bind_text(statement, 2, sourceID, -1, transient)
        sqlite3_bind_text(statement, 3, path, -1, transient)
        XCTAssertEqual(sqlite3_step(statement), SQLITE_DONE)
    }
}
