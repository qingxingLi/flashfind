import XCTest
@testable import FlashFindCore

final class ArchitectureSplitTests: XCTestCase {
    private var scratch: URL!

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("ff2-arch-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: scratch)
    }

    private func stateDirectory() -> URL {
        scratch.appendingPathComponent("app-state/trust", isDirectory: true)
    }

    private func makeController() -> NASDiagnosticsController {
        let controller = NASDiagnosticsController()
        controller.stateDirectory = { [self] in stateDirectory() }
        controller.acceptanceDirectory = { [self] in scratch }
        return controller
    }

    private func lines() throws -> [String] {
        let file = stateDirectory().deletingLastPathComponent()
            .appendingPathComponent("diagnostics")
            .appendingPathComponent("nas-search-events.jsonl")
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        return try String(contentsOf: file, encoding: .utf8)
            .split(separator: "\n").map(String.init)
    }

    func testCompletedSearchWithoutLeakIsNotRecorded() throws {
        let controller = makeController()
        controller.recordSearchFailureTrace(["event": "terminal", "resultState": "completed",
                                             "cleanupState": "cleaned"])
        XCTAssertTrue(try lines().isEmpty, "搜索正常结束不该占用诊断文件")
    }

    func testCompletedButLeakedIsRecorded() throws {
        let controller = makeController()
        controller.recordSearchFailureTrace(["event": "terminal", "resultState": "completed",
                                             "cleanupState": "pending"])
        XCTAssertEqual(try lines().count, 1, "任务没清掉就必须留痕")
    }

    func testRoutineConnectionEventsAreNotRecorded() throws {
        let controller = makeController()
        for event in ["capabilities", "sessionState", "authState", "scopeState", "trustState"] {
            controller.recordSearchFailureTrace(["event": event, "sourceID": "s1"])
        }
        let written = try lines()
        XCTAssertTrue(written.isEmpty, "常规连接事件不得进诊断：\(written)")
    }

    func testSuccessfulDisconnectIsNotRecorded() throws {
        let controller = makeController()
        controller.recordSearchFailureTrace(["event": "terminal", "resultState": "disconnected"])
        XCTAssertTrue(try lines().isEmpty)
    }

    func testQueryTextIsNeverWritten() throws {
        let controller = makeController()
        controller.recordSearchFailureTrace(["event": "terminal", "resultState": "failed",
                                             "sourceID": "s1", "query": "季度报告", "fileName": "工资表.xlsx"])
        let written = try lines()
        XCTAssertEqual(written.count, 1)
        XCTAssertFalse(written[0].contains("季度报告"), "查询词不得落盘：\(written[0])")
        XCTAssertFalse(written[0].contains("工资表"), "文件名不得落盘：\(written[0])")
        XCTAssertTrue(written[0].contains("s1"), "sourceID 这类结构化字段要保留")
    }

    func testFailureCarriesApiAndMethod() throws {
        let controller = makeController()
        controller.recordSearchFailureTrace(["event": "terminal", "resultState": "failed",
                                             "error": ["kind": "AuthenticationFailed",
                                                       "api": "SYNO.API.Auth", "method": "login"]])
        let written = try lines()
        XCTAssertTrue(written[0].contains("SYNO.API.Auth"), "要带上出错的 API：\(written[0])")
        XCTAssertTrue(written[0].contains("login"), "要带上出错的方法：\(written[0])")
    }
}

@MainActor
final class NASConnectionManagerTests: XCTestCase {
    private var scratch: URL!

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("ff2-conn-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: scratch)
    }

    private func config(_ id: String, port: Int = 5001) -> NASSourceConfig {
        NASSourceConfig(id: id, host: "192.168.1.96", port: port, username: "nasuser", scopes: ["/示例共享"])
    }

    private func prepareResources() throws -> URL {
        let resources = scratch.appendingPathComponent("Resources", isDirectory: true)
        let bin = resources.appendingPathComponent("MyNAS/bin", isDirectory: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: bin.appendingPathComponent("mynas-core").path, contents: Data("#!/bin/sh\n".utf8))
        return resources
    }

    func testRebuildKeepsProviderWhenConfigUnchanged() async throws {
        let manager = NASConnectionManager()
        XCTAssertTrue(manager.ensureBridge(resourceDirectory: try prepareResources()))
        manager.onProvidersChanged = { _ in }

        manager.rebuild(configs: [config("a")], queryBudgetMs: 60_000, mountService: nil)
        let first = manager.provider(for: "a")
        manager.rebuild(configs: [config("a")], queryBudgetMs: 60_000, mountService: nil)
        let second = manager.provider(for: "a")

        XCTAssertTrue(first === second, "配置未变就必须是同一个实例（否则登录态丢失）")
    }

    func testRebuildReplacesProviderWhenConfigChanged() async throws {
        let manager = NASConnectionManager()
        XCTAssertTrue(manager.ensureBridge(resourceDirectory: try prepareResources()))
        manager.rebuild(configs: [config("a", port: 5001)], queryBudgetMs: 60_000, mountService: nil)
        let first = manager.provider(for: "a")

        manager.rebuild(configs: [config("a", port: 5002)], queryBudgetMs: 60_000, mountService: nil)
        let second = manager.provider(for: "a")

        XCTAssertTrue(first !== second, "端口变了就必须重建")
        XCTAssertEqual(second?.resolvedPort, 5002)
    }

    func testDisabledSourceIsDroppedAndNotified() async throws {
        let manager = NASConnectionManager()
        XCTAssertTrue(manager.ensureBridge(resourceDirectory: try prepareResources()))
        var notified: [[String: NASSearchProvider]] = []
        manager.onProvidersChanged = { notified.append($0) }

        var disabled = config("a"); disabled.enabled = false
        manager.rebuild(configs: [disabled], queryBudgetMs: 60_000, mountService: nil)

        XCTAssertNil(manager.provider(for: "a"), "停用的来源不该有 Provider")
        XCTAssertEqual(notified.count, 1, "集合变化必须通知外部，否则界面停在旧状态")
    }

    func testEveryProviderGetsAutoReconnect() async throws {
        let manager = NASConnectionManager()
        XCTAssertTrue(manager.ensureBridge(resourceDirectory: try prepareResources()))
        manager.rebuild(configs: [config("a"), config("b")], queryBudgetMs: 60_000, mountService: nil)

        XCTAssertNotNil(manager.provider(for: "a")?.autoReconnect)
        XCTAssertNotNil(manager.provider(for: "b")?.autoReconnect)
    }

    func testDevelopmentStateDirectoryStaysInsideTheBuildDirectory() throws {
        let manager = NASConnectionManager()
        FileManager.default.createFile(
            atPath: scratch.appendingPathComponent("README-目录说明.md").path, contents: Data())
        XCTAssertTrue(manager.ensureBridge(resourceDirectory: try prepareResources()))

        let state = try XCTUnwrap(manager.stateDirectory)
        XCTAssertTrue(state.path.hasSuffix("/.build/mynas-state/trust"),
                      "状态目录应落在项目根的 .build 下：\(state.path)")
        XCTAssertFalse(state.path.contains("工作区"),
                       "状态目录不该再指向任何内部工作区：\(state.path)")
    }

    func testMissingResourcesIsReported() {
        let manager = NASConnectionManager()
        let empty = scratch.appendingPathComponent("empty", isDirectory: true)
        XCTAssertFalse(manager.ensureBridge(resourceDirectory: empty))
        XCTAssertNil(manager.bridge)
    }

}
