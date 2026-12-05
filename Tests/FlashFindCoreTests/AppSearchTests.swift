import XCTest
@testable import FlashFindCore

final class AppSearchTests: XCTestCase {

    private func app(_ name: String) -> AppSearchCandidate {
        AppSearchCandidate(name: name, url: URL(fileURLWithPath: "/Applications/\(name).app"))
    }


    func testScanListsOnlyTopLevelAppBundles() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ff-app-catalog-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let manager = FileManager.default
        try manager.createDirectory(at: root.appendingPathComponent("WPS Office.app"), withIntermediateDirectories: true)
        try manager.createDirectory(at: root.appendingPathComponent("Safari.app"), withIntermediateDirectories: true)
        try manager.createDirectory(at: root.appendingPathComponent("Utilities.appext"), withIntermediateDirectories: true)
        try manager.createDirectory(at: root.appendingPathComponent("Plain Folder"), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: root.appendingPathComponent("说明.txt"))
        try manager.createDirectory(at: root.appendingPathComponent("Nested/Deep.app"), withIntermediateDirectories: true)

        let found = AppCatalog.scan(directories: [root])
        XCTAssertEqual(Set(found.map(\.name)), ["WPS Office", "Safari"])
        XCTAssertEqual(found.count, 2, "嵌套与 non-.app 条目都不该出现")
    }

    func testScanSkipsDirectoriesThatDoNotExist() {
        let missing = FileManager.default.temporaryDirectory
            .appendingPathComponent("ff-does-not-exist-\(UUID().uuidString)")
        XCTAssertTrue(AppCatalog.scan(directories: [missing]).isEmpty)
    }

    func testScanDropsTheExtensionFromTheDisplayName() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ff-app-name-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("闪寻.app"), withIntermediateDirectories: true)
        let found = AppCatalog.scan(directories: [root])
        XCTAssertEqual(found.map(\.name), ["闪寻"])
        XCTAssertEqual(found.first?.url.lastPathComponent, "闪寻.app")
    }


    func testEmptyQueryMatchesNothing() {
        let apps = [self.app("Safari"), self.app("Notes")]
        XCTAssertTrue(AppCatalog.matches(apps, query: "").isEmpty)
        XCTAssertTrue(AppCatalog.matches(apps, query: "   ").isEmpty)
    }

    func testSubstringMatchIsCaseAndDiacriticInsensitive() {
        let apps = [self.app("Safari"), self.app("WPS Office")]
        XCTAssertEqual(AppCatalog.matches(apps, query: "saf").map(\.name), ["Safari"])
        XCTAssertEqual(AppCatalog.matches(apps, query: "SAFARI").map(\.name), ["Safari"])
        XCTAssertEqual(AppCatalog.matches(apps, query: "office").map(\.name), ["WPS Office"])
    }

    func testExactNameBeatsPrefixBeatsSubstring() {
        let apps = [self.app("Note"), self.app("Notebook"), self.app("Quick Notes Pro")]
        let ranked = AppCatalog.matches(apps, query: "note")
        XCTAssertEqual(ranked.map(\.name), ["Note", "Notebook", "Quick Notes Pro"])
        XCTAssertEqual(AppCatalog.rank(name: "Note", query: "note"), 0)
        XCTAssertEqual(AppCatalog.rank(name: "Notebook", query: "note"), 1)
        XCTAssertEqual(AppCatalog.rank(name: "Quick Notes Pro", query: "note"), 2)
    }

    func testShorterNameWinsWithinTheSameRank() {
        let apps = [self.app("Notebook"), self.app("Notes")]
        XCTAssertEqual(AppCatalog.matches(apps, query: "note").map(\.name), ["Notes", "Notebook"])
    }

    func testLimitCapsTheResultCount() {
        let apps = (0..<50).map { self.app("App \($0)") }
        XCTAssertEqual(AppCatalog.matches(apps, query: "app", limit: 5).count, 5)
    }


    @MainActor
    func testProviderEmitsSearchingThenCompletedWithTotal() async {
        let provider = AppSearchProvider(scan: { [self.app("Safari"), self.app("Notes")] })
        var events: [ProviderEvent] = []
        await provider.search("saf", queryID: UUID()) { events.append($0) }
        XCTAssertEqual(events.count, 2)
        XCTAssertEqual(events[0].state, .searching)
        XCTAssertEqual(events[1].state, .completed)
        XCTAssertTrue(events[1].isTerminal)
        XCTAssertEqual(events[1].reportedTotal, 1)
    }

    @MainActor
    func testProviderMapsCandidatesToOpenableRows() async {
        let provider = AppSearchProvider(scan: { [self.app("Safari")] })
        var events: [ProviderEvent] = []
        await provider.search("safari", queryID: UUID()) { events.append($0) }
        let rows = events.last?.results ?? []
        XCTAssertEqual(rows.count, 1)
        let row = rows[0]
        XCTAssertEqual(row.name, "Safari")
        XCTAssertEqual(row.kind, "app")
        XCTAssertEqual(row.sourceID, SearchSource.apps.id)
        XCTAssertEqual(row.sourceType, .local)
        XCTAssertEqual(row.localURL?.lastPathComponent, "Safari.app")
        XCTAssertEqual(row.rank, 0, "整名命中必须是 rank 0，排在本机文件前面")
        XCTAssertTrue(row.id.hasPrefix("app:"), "结果 id 要有自己的前缀，不能和文件行撞")
    }

    @MainActor
    func testProviderTerminatesOnEmptyQuery() async {
        let provider = AppSearchProvider(scan: { [self.app("Safari")] })
        var events: [ProviderEvent] = []
        await provider.search("", queryID: UUID()) { events.append($0) }
        XCTAssertEqual(events.last?.state, .completed)
        XCTAssertEqual(events.last?.reportedTotal, 0)
    }

    @MainActor
    func testProviderTagsEveryEventWithTheCallersQueryID() async {
        let provider = AppSearchProvider(scan: { [self.app("Safari")] })
        let id = UUID()
        var events: [ProviderEvent] = []
        await provider.search("saf", queryID: id) { events.append($0) }
        XCTAssertFalse(events.isEmpty)
        XCTAssertTrue(events.allSatisfy { $0.queryID == id }, "事件必须带调用方的 queryID")
        XCTAssertTrue(events.allSatisfy { $0.sourceID == SearchSource.apps.id }, "事件必须带来源 ID")
    }

    @MainActor
    func testCancelIsANoOpBecauseTheSearchRunsToCompletion() async {
        let provider = AppSearchProvider(scan: { [self.app("Safari")] })
        let id = UUID()
        provider.cancel(queryID: id)
        var events: [ProviderEvent] = []
        await provider.search("saf", queryID: id) { events.append($0) }
        XCTAssertEqual(events.last?.state, .completed, "取消不该让一次完整搜索发不出终态")
    }


    func testAppsSourceIsStableAndLocal() {
        XCTAssertEqual(SearchSource.apps.id, "local_apps")
        XCTAssertEqual(SearchSource.apps.displayName, "应用程序")
        XCTAssertEqual(SearchSource.apps.type, .local)
        XCTAssertNotEqual(SearchSource.apps.id, SearchSource.local.id, "不能和本机文件来源共用 id")
    }
}
