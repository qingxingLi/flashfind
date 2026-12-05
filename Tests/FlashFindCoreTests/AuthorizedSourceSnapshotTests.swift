import XCTest
@testable import FlashFindCore

final class AuthorizedSourceSnapshotTests: XCTestCase {

    private func scope(_ ids: [String], warnings: [String] = []) -> AuthorizationScope {
        AuthorizationScope(granting: .allow(sources: ids, warnings: warnings))!
    }

    private func registry(_ pairs: [(String, String)]) -> [AuthoritySource] {
        pairs.map { AuthoritySource(id: $0.0, name: $0.1) }
    }


    func testOnlyAuthorizedSourcesAreInTheSnapshot() {
        let snapshot = AuthorizedSourceSnapshot(
            scope: scope(["local_mac", "src_nas_work"]),
            registry: registry([("src_nas_private", "Private Archive"),
                                ("local_mac", "This Mac"),
                                ("src_nas_work", "Work NAS")]))

        XCTAssertEqual(snapshot.ids, ["local_mac", "src_nas_work"])
        XCTAssertFalse(snapshot.contains("src_nas_private"))
        XCTAssertEqual(snapshot.namedSources.map(\.name), ["This Mac", "Work NAS"],
                       "未授权来源的名字不许进快照")
    }

    func testAnUnauthorizedNameIsNotReachableAnyWay() {
        let snapshot = AuthorizedSourceSnapshot(
            scope: scope(["local_mac"]),
            registry: registry([("local_mac", "This Mac"), ("src_nas_private", "Private Archive")]))

        XCTAssertEqual(snapshot.namedSources.count, 1)
        XCTAssertFalse(snapshot.namedSources.contains { $0.name.contains("Private") })
        XCTAssertFalse(snapshot.contains("src_nas_private"))
    }


    func testIDsAreSortedAndDeduplicated() {
        let snapshot = AuthorizedSourceSnapshot(
            scope: scope(["src_nas_work", "local_mac", "src_nas_work"]),
            registry: registry([("src_nas_work", "Work NAS"),
                                ("local_mac", "This Mac"),
                                ("src_nas_work", "Work NAS (duplicate)")]))

        XCTAssertEqual(snapshot.ids, ["local_mac", "src_nas_work"], "既没排序也没去重")
        XCTAssertEqual(snapshot.count, 2)
        XCTAssertEqual(snapshot.namedSources.map(\.id), ["local_mac", "src_nas_work"],
                       "名字的输出顺序也必须跟 ids 一致")
    }

    func testADuplicateRegistryEntryDoesNotCrashOrSwapTheName() {
        let snapshot = AuthorizedSourceSnapshot(
            scope: scope(["local_mac"]),
            registry: registry([("local_mac", "First"), ("local_mac", "Second")]))

        XCTAssertEqual(snapshot.namedSources.map(\.name), ["First"])
    }


    func testAnIDWithoutANameIsExecutableButNotListed() {
        let snapshot = AuthorizedSourceSnapshot(
            scope: scope(["src_nas_work"]),
            registry: registry([("src_nas_other", "Other")]))

        XCTAssertEqual(snapshot.ids, ["src_nas_work"], "id 来自授权范围，不来自注册表")
        XCTAssertTrue(snapshot.contains("src_nas_work"))
        XCTAssertTrue(snapshot.namedSources.isEmpty, "没有名字就不许出现在 list_sources")
    }


    func testWarningsComeFromTheScopeVerbatim() {
        let snapshot = AuthorizedSourceSnapshot(
            scope: scope(["local_mac"], warnings: ["source_denied:src_nas_gone"]),
            registry: registry([("local_mac", "This Mac")]))

        XCTAssertEqual(snapshot.warnings, ["source_denied:src_nas_gone"])
        XCTAssertFalse(snapshot.warnings.joined().contains("Gone NAS"),
                       "warnings 里只许有 id，不许有来源名")
    }


    func testTheSnapshotHasNoWayToGrow() throws {
        let source = try String(contentsOf: Self.clientRoot
            .appendingPathComponent("Sources/FlashFindCore/MCP/AuthorizedSourceSnapshot.swift"),
            encoding: .utf8)
        XCTAssertTrue(source.contains("public let ids"), "ids 必须是 let")
        for marker in ["func append", "func insert", "func add(", "var ids"] {
            XCTAssertFalse(source.contains(marker), "快照出现了可增长入口：\(marker)")
        }
    }


    @MainActor
    func testTheExecutionHandleIsFetchedBySourceIDNotByWhicheverComesFirst() async {
        let macProvider = NilProvider(id: "local_mac")
        let workProvider = NilProvider(id: "src_nas_work")
        let scheduler = SearchScheduler(providers: [])
        let snapshot = AuthorizedSourceSnapshot(
            scope: scope(["local_mac", "src_nas_work"]),
            registry: [
                AuthoritySource(id: "local_mac", name: "This Mac",
                                execution: SourceExecutionHandle(provider: macProvider,
                                                                 scheduler: scheduler)),
                AuthoritySource(id: "src_nas_work", name: "Work NAS",
                                execution: SourceExecutionHandle(provider: workProvider,
                                                                 scheduler: scheduler)),
            ])

        XCTAssertTrue(snapshot.execution(for: "local_mac")?.provider === macProvider,
                      "local_mac 拿到的不是自己的 provider")
        XCTAssertTrue(snapshot.execution(for: "src_nas_work")?.provider === workProvider,
                      "src_nas_work 拿到的不是自己的 provider")
        XCTAssertNil(snapshot.execution(for: "src_nas_private"),
                     "不在快照里的 id 不许拿到任何执行句柄")
    }

    @MainActor
    func testHasProviderIsAStaticFactConfinedToTheAuthorizedScope() {
        let scheduler = SearchScheduler(providers: [])
        let snapshot = AuthorizedSourceSnapshot(
            scope: scope(["local_mac", "src_nas_work"]),
            registry: [
                AuthoritySource(id: "local_mac", name: "This Mac",
                                execution: SourceExecutionHandle(
                                    provider: NilProvider(id: "local_mac"), scheduler: scheduler)),
                AuthoritySource(id: "src_nas_work", name: "Work NAS"),
                AuthoritySource(id: "src_nas_private", name: "Private Archive",
                                execution: SourceExecutionHandle(
                                    provider: NilProvider(id: "src_nas_private"), scheduler: scheduler))
            ])

        XCTAssertTrue(snapshot.hasProvider(for: "local_mac"))
        XCTAssertFalse(snapshot.hasProvider(for: "src_nas_work"),
                       "授权了但没句柄，必须如实说 false，不能当成健康")
        XCTAssertFalse(snapshot.hasProvider(for: "src_nas_private"),
                       "未授权 id 不许回答 true")
        XCTAssertFalse(snapshot.hasProvider(for: "no_such_source"))
    }


    private final class NilProvider: SearchProvider, @unchecked Sendable {
        let source: SearchSource
        init(id: String) {
            self.source = SearchSource(id: id, name: id, type: .nas, displayName: id)
        }
        func search(_ text: String, queryID: UUID, owner: SearchOwner,
                    emit: @escaping @MainActor (ProviderEvent) -> Void) async {}
        func search(_ text: String, queryID: UUID,
                    emit: @escaping @MainActor (ProviderEvent) -> Void) async {}
        func cancel(queryID: UUID) {}
    }

    private static var clientRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }
}
