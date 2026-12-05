import XCTest
@testable import FlashFindCore

private final class RouteCounter: @unchecked Sendable {

    private let lock = NSLock()
    private var value = 0

    func bump() { lock.withLock { value += 1 } }

    var count: Int { lock.withLock { value } }
}

final class AuthorityServiceTests: XCTestCase {

    private let mac = "local_mac"
    private let work = "src_nas_work"
    private let archive = "src_nas_private"

    private var root = ""
    private var path = ""
    private var listeners: [AuthorityListener] = []

    override func setUpWithError() throws {
        root = "/tmp/ff-svc-\(UUID().uuidString.prefix(8))"
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        path = root + "/mcp.sock"
    }

    override func tearDown() {
        for listener in listeners { listener.stop() }
        listeners = []
        try? FileManager.default.removeItem(atPath: root)
    }

    private final class Holder: @unchecked Sendable {

        private let lock = NSLock()
        private var settingsValue: AIAccessSettings
        private var sourcesValue: [AuthoritySource]
        private var settingsReads = 0
        private var sourcesReads = 0

        init(settings: AIAccessSettings, sources: [AuthoritySource]) {
            self.settingsValue = settings
            self.sourcesValue = sources
        }

        var currentSettings: AIAccessSettings {
            lock.withLock {
                settingsReads += 1
                return settingsValue
            }
        }

        var currentSources: [AuthoritySource] {
            lock.withLock {
                sourcesReads += 1
                return sourcesValue
            }
        }

        var settingsReadCount: Int { lock.withLock { settingsReads } }
        var sourcesReadCount: Int { lock.withLock { sourcesReads } }

        func update(settings: AIAccessSettings? = nil, sources: [AuthoritySource]? = nil) {
            lock.withLock {
                if let settings { settingsValue = settings }
                if let sources { sourcesValue = sources }
            }
        }
    }

    private func sources(_ ids: [String]) -> [AuthoritySource] {
        ids.map { AuthoritySource(id: $0, name: name(of: $0)) }
    }

    private func name(of id: String) -> String {
        switch id {
        case mac:     return "This Mac"
        case work:    return "Work NAS"
        case archive: return "Private Archive"
        default:      return "Source \(id)"
        }
    }

    private func enabled(_ ids: [String]) -> AIAccessSettings {
        AIAccessSettings(isEnabled: true, allowedSources: Set(ids))
    }

    private func service(_ holder: Holder,
                         route: RoutingAuthorityService.Router? = nil,
                         store: FileReferenceStore? = nil)
        -> RoutingAuthorityService {
        if let route {
            return RoutingAuthorityService(settings: { holder.currentSettings },
                                           sources: { holder.currentSources },
                                           route: route,
                                           referenceStore: store)
        }
        return RoutingAuthorityService(settings: { holder.currentSettings },
                                       sources: { holder.currentSources },
                                       referenceStore: store)
    }

    private func temporaryStoreURL() -> URL {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("ff2-ref-\(UUID().uuidString)", isDirectory: true)
        return directory.appendingPathComponent("ai-file-reference.sqlite")
    }

    private func job(_ op: AuthorityWire.Operation,
                     _ arguments: [String: AuthorityWire.Value] = [:]) -> AuthorityJob {

        AuthorityJob(id: UUID().uuidString, op: op, arguments: arguments)
    }

    @discardableResult
    private func serve(_ service: any AuthorityServing) -> AuthorityListener {
        let listener = AuthorityListener(path: path, service: service, log: { _ in })
        listeners.append(listener)
        XCTAssertTrue(listener.start().isListening, "监听没起来")
        return listener
    }

    private func rawExchange(_ request: AuthorityWire.Request) throws -> AuthorityWire.Response {
        try Self.exchange(request, path: path)
    }

    private static func exchange(_ request: AuthorityWire.Request,
                                 path: String) throws -> AuthorityWire.Response {
        let fd = try UnixSocket.connect(path)
        defer { close(fd) }
        try UnixSocket.writeAll(fd, try AuthorityWire.line(request))
        _ = shutdown(fd, SHUT_WR)
        let data = try UnixSocket.readLine(fd, maxBytes: AuthorityLimits().maxResponseBytes,
                                           deadline: Date().addingTimeInterval(5),
                                           idleTimeout: 5)
        return try AuthorityWire.decodeResponse(data)
    }

    private func rawExchangeInBackground(_ request: AuthorityWire.Request) async throws
        -> AuthorityWire.Response {
        let path = self.path
        return try await Task.detached { try Self.exchange(request, path: path) }.value
    }

    private func listPayload(_ outcome: ToolOutcome) throws -> [[String: Any]] {
        guard case .success(let json) = outcome else {
            XCTFail("不是成功结果：\(outcome)")
            throw NotSuccess()
        }
        let parsed = try JSONSerialization.jsonObject(with: Data(json.utf8))
        let object = try XCTUnwrap(parsed as? [String: Any], "返回体不是对象：\(json)")
        return try XCTUnwrap(object["sources"] as? [[String: Any]], "没有 sources 数组：\(json)")
    }

    private func listed(_ outcome: ToolOutcome) throws -> [[String: String]] {
        try listPayload(outcome).map { item in
            ["source_id": item["source_id"] as? String ?? "",
             "name": item["name"] as? String ?? ""]
        }
    }

    private func listedRaw(_ outcome: ToolOutcome) throws -> [[String: Any]] {
        try listPayload(outcome)
    }

    private struct NotSuccess: Error {}

    func testListSourcesReportsProviderStateAndPathRootKind() async throws {
        let holder = Holder(settings: enabled([mac, work]), sources: sources([mac, work]))
        let items = try listedRaw(await service(holder).handle(job(.listSources)))

        XCTAssertEqual(items.count, 2)

        XCTAssertEqual(items.compactMap { $0["has_provider"] as? Bool }, [false, false])

        XCTAssertEqual(items.compactMap { $0["path_root_kind"] as? String },
                       ["filesystem_root", "device_search_root"])
    }

    func testListSourcesIsDisabledWhenAIIsOff() async {
        let off = Holder(settings: AIAccessSettings(isEnabled: false, allowedSources: [mac]),
                         sources: sources([mac]))
        let outcome = await service(off).handle(job(.listSources))

        XCTAssertEqual(outcome, .failure(code: "mcp_disabled",
                                         message: PermissionPolicy.switchOffMessage))
    }

    func testListSourcesIsDisabledWhenNothingIsUsable() async {
        let holder = Holder(settings: enabled([archive]), sources: sources([mac, work]))
        let outcome = await service(holder).handle(job(.listSources))

        XCTAssertEqual(outcome, .failure(code: "mcp_disabled",
                                         message: PermissionPolicy.nothingAuthorizedMessage))
    }

    func testListSourcesReturnsOnlyAllowedSources() async throws {
        let holder = Holder(settings: enabled([mac]), sources: sources([mac, work]))
        let items = try listed(await service(holder).handle(job(.listSources)))

        XCTAssertEqual(items, [["source_id": mac, "name": "This Mac"]])
    }

    func testListSourcesIsSortedBySourceID() async throws {
        let holder = Holder(settings: enabled([work, mac, archive]),
                            sources: sources([work, archive, mac]))
        let items = try listed(await service(holder).handle(job(.listSources)))

        XCTAssertEqual(items.map { $0["source_id"] }, [mac, archive, work],
                       "输出顺序必须由 list_sources 自己保证，不能靠注册表恰好有序")
    }

    func testUnauthorizedSourceNeverAppearsInListSources() async throws {
        let holder = Holder(settings: enabled([mac, work]),
                            sources: sources([mac, work, archive]))
        guard case .success(let json) = await service(holder).handle(job(.listSources)) else {
            return XCTFail("应当成功")
        }

        XCTAssertFalse(json.contains(archive), "未授权来源的 id 出现在返回里：\(json)")
        XCTAssertFalse(json.contains("Private Archive"), "未授权来源的名字出现在返回里：\(json)")
        XCTAssertTrue(json.contains(work), "已授权的来源应当出现")
    }

    func testRevokingASourceTakesEffectOnTheNextRequest() async throws {
        let holder = Holder(settings: enabled([mac, work]), sources: sources([mac, work]))
        serve(service(holder))
        let link = UnixSocketAuthorityLink(path: path)

        let first = try listed(await link.call(tool: "list_sources", arguments: ToolArguments()))
        XCTAssertEqual(first.map { $0["source_id"] }, [mac, work])

        holder.update(settings: enabled([work]))

        let second = try listed(await link.call(tool: "list_sources", arguments: ToolArguments()))
        XCTAssertEqual(second.map { $0["source_id"] }, [work],
                       "撤销授权后下一次请求还看得见：事实被缓存了")
        XCTAssertEqual(holder.settingsReadCount, 2, "两次请求应当各读一次设置")
    }

    func testDeletingTheLastAllowedSourceDisablesTheService() async throws {
        let holder = Holder(settings: enabled([work]), sources: sources([work]))
        serve(service(holder))
        let link = UnixSocketAuthorityLink(path: path)

        let before = try listed(await link.call(tool: "list_sources", arguments: ToolArguments()))
        XCTAssertEqual(before.map { $0["source_id"] }, [work])

        holder.update(sources: [])

        let after = await link.call(tool: "list_sources", arguments: ToolArguments())
        XCTAssertEqual(after, .failure(code: "mcp_disabled",
                                       message: PermissionPolicy.nothingAuthorizedMessage),
                       "来源删光之后还在服务，说明判定看的是旧快照")
    }

    func testTwoConcurrentRequestsEachReadTheLatestSettings() async throws {
        let holder = Holder(settings: enabled([mac, work]), sources: sources([mac, work]))
        serve(service(holder))
        let link = UnixSocketAuthorityLink(path: path)

        let outcomes = await withTaskGroup(of: ToolOutcome.self, returning: [ToolOutcome].self) { group in
            for _ in 0..<8 {
                group.addTask {
                    await link.call(tool: "list_sources", arguments: ToolArguments())
                }
            }
            var collected: [ToolOutcome] = []
            for await outcome in group { collected.append(outcome) }
            return collected
        }

        XCTAssertEqual(outcomes.count, 8)
        for outcome in outcomes {
            XCTAssertEqual(try listed(outcome).map { $0["source_id"] }, [mac, work])
        }
        XCTAssertEqual(holder.settingsReadCount, 8, "并发请求共享了一份快照")
        XCTAssertEqual(holder.sourcesReadCount, 8)
    }

    func testForgedSourceIDsFromAnotherProcessAreStillDenied() throws {
        let holder = Holder(settings: enabled([mac]), sources: sources([mac, archive]))
        serve(service(holder))

        let forged = AuthorityWire.Request(id: "forged", op: "locate",
                                           args: ["query": .string("年报"),
                                                  "source_ids": .array([.string(archive)])])
        let response = try rawExchange(forged)

        XCTAssertEqual(response.ok, false)
        XCTAssertEqual(response.error?.code, "source_denied",
                       "App 相信了报文里的 source_ids：伪造一个 id 就拿到未授权来源")
        XCTAssertFalse(response.error?.message.contains(archive) ?? true,
                       "错误文案里不许出现来源 id/名字（§4.3.1）")
    }

    func testForgedButAuthorizedSourceIDsReachTheNormalPath() async throws {
        let holder = Holder(settings: enabled([mac]), sources: sources([mac]))
        serve(service(holder))

        let request = AuthorityWire.Request(id: "ok", op: "locate",
                                            args: ["query": .string("年报"),
                                                   "source_ids": .array([.string(mac)])])
        let response = try await rawExchangeInBackground(request)

        XCTAssertEqual(response.ok, false)
        XCTAssertEqual(response.error?.code, "source_unavailable",
                       "已授权来源应当过判定，卡在「没有可执行的来源」而不是「没权限」")
    }

    func testRoutingHappensExactlyOncePerRequest() async {
        let holder = Holder(settings: enabled([mac]), sources: sources([mac]))

        let counter = RouteCounter()

        let counted = service(holder) { tool, arguments, facts in
            counter.bump()
            return ToolRouter.route(tool: tool, arguments: arguments, permission: facts)
        }

        _ = await counted.handle(job(.listSources))
        XCTAssertEqual(counter.count, 1)

        holder.update(settings: AIAccessSettings(isEnabled: false, allowedSources: []))
        _ = await counted.handle(job(.listSources))
        XCTAssertEqual(counter.count, 2)
    }

    func testRecentIsRealAndSaysSoWhenThereIsNoHistoryStore() async {
        let holder = Holder(settings: enabled([mac]), sources: sources([mac]))
        let outcome = await service(holder).handle(job(.recent, [:]))
        guard case .success(let json) = outcome else {
            return XCTFail("recent 不该再是 internal_error：\(outcome)")
        }
        XCTAssertTrue(json.contains("recent_unavailable"),
                      "没有 History 库时必须如实说明，不能静默返回空列表：\(json)")
    }

    func testGetMetadataIsNoLongerNotImplemented() async {
        let holder = Holder(settings: enabled([mac]), sources: sources([mac]))
        let store = try? FileReferenceStore(url: temporaryStoreURL())
        defer { store?.close() }
        let outcome = await service(holder, store: store).handle(
            job(.getMetadata, ["file_id": .string("ff1_" + String(repeating: "0", count: 32))]))
        guard case .failure(let code, _) = outcome else {
            return XCTFail("get_metadata 对未知 id 必须是失败")
        }
        XCTAssertNotEqual(code, NotImplementedAuthorityService.code)

        XCTAssertEqual(code, MetadataExecutor.FailureCode.fileNotFound.rawValue)
    }

    func testListSourcesRejectsUndeclaredArguments() async {
        let holder = Holder(settings: enabled([mac]), sources: sources([mac]))
        let outcome = await service(holder).handle(
            job(.listSources, ["source_ids": .array([.string(archive)])]))

        guard case .failure(let code, let message) = outcome else {
            return XCTFail("应当被拒：\(outcome)")
        }
        XCTAssertEqual(code, "invalid_argument")
        XCTAssertTrue(message.contains("source_ids"))
    }

    func testNullSourceIDsIsInvalidArgumentNotOmitted() async {
        let holder = Holder(settings: enabled([mac]), sources: sources([mac]))
        let outcome = await service(holder).handle(
            job(.locate, ["query": .string("q"), "source_ids": .null]))

        XCTAssertEqual(outcome, .failure(code: "invalid_argument",
                                         message: "source_ids must be an array of source_id strings. "
                                                + "Omit it to search every authorized source."))
    }

    func testEmptySourceIDsIsDeniedRatherThanOmitted() async {
        let holder = Holder(settings: enabled([mac]), sources: sources([mac]))
        let outcome = await service(holder).handle(
            job(.locate, ["query": .string("q"), "source_ids": .array([])]))

        XCTAssertEqual(outcome, .failure(code: "source_denied",
                                         message: PermissionPolicy.nothingRequestedMessage))
    }

    func testTheExecutorUsesTheSnapshotThatWasAuthorized() async throws {
        let macID = mac, workID = work
        let reads = RouteCounter()
        let service = RoutingAuthorityService(
            settings: { AIAccessSettings(isEnabled: true, allowedSources: [macID, workID]) },
            sources: {
                reads.bump()

                return reads.count == 1
                    ? [AuthoritySource(id: macID, name: "This Mac"),
                       AuthoritySource(id: workID, name: "Work NAS")]
                    : [AuthoritySource(id: "src_nas_new", name: "Brand New NAS")]
            })

        let items = try listed(await service.handle(job(.listSources)))

        XCTAssertEqual(items.map { $0["source_id"] }, [macID, workID])
        XCTAssertFalse(items.contains { $0["source_id"] == "src_nas_new" },
                       "执行侧又读了一次注册表：这次请求拿到了判权时并不存在的来源")
        XCTAssertEqual(reads.count, 1, "一次请求只许读一次来源")
    }

    func testADeletedSourceFailsTheRequestInsteadOfSubstitutingAnother() async {
        let workID = work
        let reads = RouteCounter()
        let service = RoutingAuthorityService(
            settings: { AIAccessSettings(isEnabled: true, allowedSources: [workID]) },
            sources: {
                reads.bump()
                return reads.count == 1
                    ? [AuthoritySource(id: workID, name: "Work NAS")]
                    : []
            })

        let outcome = await service.handle(job(.locate, ["query": .string("年报")]))

        XCTAssertEqual(outcome, .failure(code: "source_unavailable",
                                         message: LocateFailureCode.sourceUnavailable.message))
        XCTAssertEqual(reads.count, 1, "一次请求只许读一次来源")
    }

    private final class StubProvider: SearchProvider, @unchecked Sendable {

        let source: SearchSource
        private let rows: [SearchResult]
        private let state: ProviderSearchState
        private(set) var searchCount = 0
        private(set) var owners: [SearchOwner] = []

        init(id: String, rows: [SearchResult], state: ProviderSearchState = .completed) {
            self.source = SearchSource(id: id, name: id, type: .nas, displayName: id)
            self.rows = rows
            self.state = state
        }

        func search(_ text: String, queryID: UUID, owner: SearchOwner,
                    emit: @escaping @MainActor (ProviderEvent) -> Void) async {
            searchCount += 1
            owners.append(owner)
            emit(ProviderEvent(queryID: queryID, sourceID: source.id, results: rows, state: state))
        }

        func search(_ text: String, queryID: UUID,
                    emit: @escaping @MainActor (ProviderEvent) -> Void) async {
            await search(text, queryID: queryID, owner: .ui, emit: emit)
        }

        func cancel(queryID: UUID) {}
    }

    private func located(_ outcome: ToolOutcome) throws -> [String: Any] {
        guard case .success(let json) = outcome else {
            XCTFail("不是成功结果：\(outcome)")
            throw NotSuccess()
        }
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    }

    private func stubRow(_ path: String) -> SearchResult {
        SearchResult(id: path, name: (path as NSString).lastPathComponent, relativePath: path,
                     sourceID: nil, sourceName: "", kind: "file", size: 1, localURL: nil)
    }

    @MainActor
    func testLocateReturnsTheFrozenPayloadThroughTheSocket() async throws {
        let macID = mac
        let provider = StubProvider(id: macID, rows: [stubRow("/Users/example/年报.pdf")])
        let scheduler = SearchScheduler(providers: [provider])
        let service = RoutingAuthorityService(
            settings: { AIAccessSettings(isEnabled: true, allowedSources: [macID]) },
            sources: { [AuthoritySource(id: macID, name: "This Mac",
                                        execution: SourceExecutionHandle(provider: provider,
                                                                         scheduler: scheduler))] },
            timing: LocateExecutor.Timing(now: { Date(timeIntervalSince1970: 1_800_000_000) }))
        serve(service)
        let link = UnixSocketAuthorityLink(path: path)

        let body = try located(await link.call(tool: "locate",
                                               arguments: ToolArguments(["query": .string("年报")])))
        XCTAssertEqual(body["truncated"] as? Bool, false)
        XCTAssertEqual(body["limit_applied"] as? Int, 5)
        XCTAssertEqual(body["warnings"] as? [String], [])

        let hit = try XCTUnwrap((body["results"] as? [[String: Any]])?.first)
        XCTAssertEqual(hit["relative_path"] as? String, "Users/example/年报.pdf")
        XCTAssertEqual(hit["source_id"] as? String, macID)
        XCTAssertEqual(hit["kind"] as? String, "file")

        let fileID = try XCTUnwrap(hit["file_id"] as? String)
        XCTAssertNotNil(FileID.parse(fileID), "返回的 file_id 自己都解析不了：\(fileID)")
    }

    @MainActor
    func testLocateUsesTheProviderFromTheSameReadAsThePermissionDecision() async {
        let first = StubProvider(id: mac, rows: [stubRow("/Users/example/年报.pdf")])
        let second = StubProvider(id: mac, rows: [stubRow("/Users/example/别的.pdf")])
        let reads = RouteCounter()
        let scheduler = SearchScheduler(providers: [first, second])
        let macID = mac

        let service = RoutingAuthorityService(
            settings: { AIAccessSettings(isEnabled: true, allowedSources: [macID]) },
            sources: {
                reads.bump()
                let provider = reads.count == 1 ? first : second
                return [AuthoritySource(id: macID, name: "This Mac",
                                        execution: SourceExecutionHandle(provider: provider,
                                                                         scheduler: scheduler))]
            })

        let body = try? located(await service.handle(job(.locate, ["query": .string("年报")])))
        XCTAssertEqual(reads.count, 1, "一次请求只许读一次来源")
        XCTAssertEqual(first.searchCount, 1)
        XCTAssertEqual(second.searchCount, 0, "执行侧又读了一次：搜的是另一个 provider")
        XCTAssertEqual((body?["results"] as? [[String: Any]])?.first?["name"] as? String,
                       "年报.pdf")
    }

    @MainActor
    func testSearchReachesTheProviderThroughTheSameAuthority() async throws {
        let macID = mac
        let provider = StubProvider(id: macID, rows: [stubRow("/Users/example/年报.pdf")])
        let scheduler = SearchScheduler(providers: [provider])
        let service = RoutingAuthorityService(
            settings: { AIAccessSettings(isEnabled: true, allowedSources: [macID]) },
            sources: { [AuthoritySource(id: macID, name: "This Mac",
                                        execution: SourceExecutionHandle(provider: provider,
                                                                         scheduler: scheduler))] })
        serve(service)
        let link = UnixSocketAuthorityLink(path: path)

        let body = try located(await link.call(tool: "search",
                                               arguments: ToolArguments(["query": .string("年报")])))
        XCTAssertEqual(body["limit_applied"] as? Int, 10, "search 的默认条数是 10")
        XCTAssertEqual(body["truncated"] as? Bool, false)

        let hit = try XCTUnwrap((body["results"] as? [[String: Any]])?.first)
        XCTAssertEqual(Set(hit.keys),
                       ["file_id", "name", "relative_path", "source_id", "kind"],
                       "search 的结果不许带 score / reasons")
        XCTAssertEqual(hit["relative_path"] as? String, "Users/example/年报.pdf")
    }

    @MainActor
    func testLocateManyReturnsOneGroupPerQueryInInputOrder() async throws {
        let macID = mac
        let provider = StubProvider(id: macID, rows: [stubRow("/Users/example/年报.pdf")])
        let scheduler = SearchScheduler(providers: [provider])
        let service = RoutingAuthorityService(
            settings: { AIAccessSettings(isEnabled: true, allowedSources: [macID]) },
            sources: { [AuthoritySource(id: macID, name: "This Mac",
                                        execution: SourceExecutionHandle(provider: provider,
                                                                         scheduler: scheduler))] })
        serve(service)
        let link = UnixSocketAuthorityLink(path: path)

        let body = try located(await link.call(
            tool: "locate_many",
            arguments: ToolArguments(["queries": .stringArray(["甲", "乙", "丙"])])))

        let groups = try XCTUnwrap(body["queries"] as? [[String: Any]])
        XCTAssertEqual(groups.compactMap { $0["query"] as? String }, ["甲", "乙", "丙"])
        XCTAssertEqual(body["limit_applied"] as? Int, 3, "per_query_limit 的默认值是 3")
        XCTAssertEqual(groups.map { ($0["results"] as? [Any])?.count }, [1, 1, 1])
        XCTAssertEqual(provider.searchCount, 3, "三条子查询各打一次 provider")

        let owners = Set(provider.owners.map { "\($0)" })
        XCTAssertEqual(owners.count, 1, "三条子查询必须是同一个 owner：\(owners)")
    }

    @MainActor
    func testEachWireRequestReachesTheProviderAsItsOwnOwner() async throws {
        let provider = StubProvider(id: mac, rows: [stubRow("/Users/example/年报.pdf")])
        let scheduler = SearchScheduler(providers: [provider])
        let macID = mac
        let service = RoutingAuthorityService(
            settings: { AIAccessSettings(isEnabled: true, allowedSources: [macID]) },
            sources: { [AuthoritySource(id: macID, name: "This Mac",
                                        execution: SourceExecutionHandle(provider: provider,
                                                                         scheduler: scheduler))] })

        _ = await service.handle(AuthorityJob(id: "req-one", op: .locate,
                                              arguments: ["query": .string("年报")]))
        _ = await service.handle(AuthorityJob(id: "req-two", op: .locate,
                                              arguments: ["query": .string("年报")]))

        XCTAssertEqual(provider.owners.count, 2, "两次请求没有各搜一次")

        guard provider.owners.count == 2 else { return }
        XCTAssertNotEqual(provider.owners[0], provider.owners[1], "两个请求共用了同一个 owner")
        XCTAssertFalse(provider.owners.contains(.ui), "MCP 请求不许冒充 GUI")
    }
}
