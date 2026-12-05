import XCTest
@testable import FlashFindCore

@MainActor
final class ProviderRegistryBehaviourTests: XCTestCase {

    private var scratch: URL!

    override func setUp() async throws {
        scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("ff-registry-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        let bin = scratch.appendingPathComponent("Resources/MyNAS/bin", isDirectory: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: bin.appendingPathComponent("mynas-core").path,
                                       contents: Data("#!/bin/sh\n".utf8))
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: scratch)
    }

    private func config(_ id: String) -> NASSourceConfig {
        NASSourceConfig(id: id, name: id, vendor: .synology, host: "nas.example.com",
                        port: 5001, username: "u", scopes: ["/share"], enabled: true)
    }

    private func makeManager() throws -> NASConnectionManager {
        let manager = NASConnectionManager()
        let resources = scratch.appendingPathComponent("Resources", isDirectory: true)
        XCTAssertTrue(manager.ensureBridge(resourceDirectory: resources), "桥接层建立失败")
        return manager
    }

    func testInstallRegistersAndPublishesTheSameInstance() throws {
        let manager = try makeManager()
        var published: [[String: NASSearchProvider]] = []
        manager.onProvidersChanged = { published.append($0) }
        manager.rebuild(configs: [config("a")], queryBudgetMs: 60_000, mountService: nil)
        let first = try XCTUnwrap(manager.provider(for: "a"))
        published.removeAll()

        manager.install(first)
        XCTAssertEqual(published.count, 1, "install 必须发布一次，否则界面拿到的是旧表")
        XCTAssertTrue(published[0]["a"] === first, "发布的必须就是交进去的那个实例，不是新造的")
        XCTAssertTrue(manager.provider(for: "a") === first)
    }

    func testDisconnectKeepsTheProviderAndDoesNotRepublish() async throws {
        let manager = try makeManager()
        manager.rebuild(configs: [config("a"), config("b")], queryBudgetMs: 60_000, mountService: nil)
        var publishes = 0
        manager.onProvidersChanged = { _ in publishes += 1 }

        await manager.disconnectOne("a")
        XCTAssertNotNil(manager.provider(for: "a"), "断开 ≠ 移除：来源必须留在表里")
        XCTAssertNotNil(manager.provider(for: "b"), "不许影响另一台")
        XCTAssertEqual(publishes, 0, "断开单台不许发布集合变化")
    }
}

final class NASMasterSwitchDecisionTests: XCTestCase {
    func testAutoEnablesOnlyWhenUserNeverTouchedIt() {
        XCTAssertTrue(NASMasterSwitchDecision.shouldAutoEnable(enabled: false, explicit: false))
        XCTAssertFalse(NASMasterSwitchDecision.shouldAutoEnable(enabled: true, explicit: false),
                       "已经开着就不用动")
        XCTAssertFalse(NASMasterSwitchDecision.shouldAutoEnable(enabled: false, explicit: true),
                       "★ 用户主动关掉过，必须原样保留（例如只想搜本机）")
    }

    func testPreviewBlocksAutomaticChanges() {
        XCTAssertFalse(NASMasterSwitchDecision.shouldAutoEnable(enabled: false, explicit: false,
                                                                allowsAutomaticChange: false),
                       "预览态不许自动改配置")
    }
}
