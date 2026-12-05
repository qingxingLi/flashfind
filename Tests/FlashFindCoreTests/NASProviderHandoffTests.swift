import XCTest
@testable import FlashFindCore

@MainActor final class NASProviderHandoffTests: XCTestCase {

    private final class HandoffBridge: MyNASBridgeTransport {
        var commands: [String] = []
        func request(_ command: String, sourceID: String, queryID: String,
                     fields: [String: Any], event: (([String: Any]) -> Void)?) async throws -> [String: Any] {
            commands.append(command)
            switch command {
            case "selectScope": return ["state": "scopeReady"]
            default: return ["status": "ok"]
            }
        }
    }

    private func makeResourceDirectory() throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("ff2-handoff-\(UUID().uuidString)")
        let bin = root.appendingPathComponent("MyNAS/bin", isDirectory: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: bin.appendingPathComponent("mynas-core").path, contents: Data("fake".utf8))
        FileManager.default.createFile(atPath: root.appendingPathComponent("README-目录说明.md").path, contents: Data())
        return root
    }

    private func makeManager(_ bridge: HandoffBridge) -> NASConnectionManager {
        NASConnectionManager { _, _ in bridge }
    }

    private func config(id: String, host: String = "nas.example", port: Int = 5001) -> NASSourceConfig {
        NASSourceConfig(id: id, name: host, host: host, port: port, username: "u", scopes: ["/share"])
    }

    private func connectWithNewInstance(manager: NASConnectionManager,
                                        config: NASSourceConfig) async throws -> NASSearchProvider {
        guard let bridge = manager.bridge else { throw HandoffFailure.noBridge }
        let provider = NASSearchProvider(bridge: bridge, config: config, port: config.port)
        _ = try await provider.selectScopes(config.scopes)
        manager.install(provider)
        return provider
    }

    private enum HandoffFailure: Error { case noBridge }


    func testInstalledProviderSurvivesRebuild() async throws {
        let bridge = HandoffBridge()
        let manager = makeManager(bridge)
        XCTAssertTrue(manager.ensureBridge(resourceDirectory: try makeResourceDirectory()))

        let source = config(id: "AAAA")
        manager.rebuild(configs: [source], queryBudgetMs: 60_000, mountService: nil)
        let blank = try XCTUnwrap(manager.provider(for: source.id))
        XCTAssertFalse(blank.ready, "重建出来的实例不该是已登录的")

        var published: [String: NASSearchProvider] = [:]
        manager.onProvidersChanged = { published = $0 }

        let loggedIn = try await connectWithNewInstance(manager: manager, config: source)
        XCTAssertTrue(loggedIn.ready)
        XCTAssertTrue(manager.provider(for: source.id) === loggedIn,
                      "交接后管理器必须持有那个已登录的实例")
        XCTAssertTrue(published[source.id] === loggedIn,
                      "交接必须把新实例发布出去，否则界面拿到的还是旧的")

        manager.rebuild(configs: [source], queryBudgetMs: 60_000, mountService: nil)
        XCTAssertTrue(manager.provider(for: source.id) === loggedIn,
                      "R02：rebuild 之后管理器应继续持有已登录实例，换成新实例等于掉线")
        XCTAssertTrue(manager.provider(for: source.id)?.ready == true,
                      "R02：rebuild 之后 ready 被压成 false，界面就会显示未连接")
    }

    func testInstallingOneSourceKeepsAnotherReady() async throws {
        let bridge = HandoffBridge()
        let manager = makeManager(bridge)
        XCTAssertTrue(manager.ensureBridge(resourceDirectory: try makeResourceDirectory()))

        let a = config(id: "AAAA", host: "a.example")
        let b = config(id: "BBBB", host: "b.example")
        manager.rebuild(configs: [a, b], queryBudgetMs: 60_000, mountService: nil)

        let first = try await connectWithNewInstance(manager: manager, config: b)
        manager.rebuild(configs: [a, b], queryBudgetMs: 60_000, mountService: nil)
        let second = try await connectWithNewInstance(manager: manager, config: a)

        XCTAssertTrue(manager.provider(for: b.id) === first, "交接 A 不该顶掉 B 的已登录实例")
        XCTAssertTrue(manager.provider(for: a.id) === second)
        XCTAssertTrue(manager.provider(for: b.id)?.ready == true)
    }

    func testReinstallDoesNotDisconnectSameSource() async throws {
        let bridge = HandoffBridge()
        let manager = makeManager(bridge)
        XCTAssertTrue(manager.ensureBridge(resourceDirectory: try makeResourceDirectory()))

        let source = config(id: "AAAA")
        manager.rebuild(configs: [source], queryBudgetMs: 60_000, mountService: nil)
        _ = try await connectWithNewInstance(manager: manager, config: source)
        bridge.commands.removeAll()
        _ = try await connectWithNewInstance(manager: manager, config: source)

        XCTAssertFalse(bridge.commands.contains("disconnect"),
                       "核心按 sourceID 存会话；交接时发 disconnect 会清掉刚建好的会话")
    }

    func testRenameKeepsSessionAndUpdatesDisplayName() async throws {
        let bridge = HandoffBridge()
        let manager = makeManager(bridge)
        XCTAssertTrue(manager.ensureBridge(resourceDirectory: try makeResourceDirectory()))

        let source = config(id: "AAAA")
        manager.rebuild(configs: [source], queryBudgetMs: 60_000, mountService: nil)
        let loggedIn = try await connectWithNewInstance(manager: manager, config: source)
        XCTAssertTrue(loggedIn.ready)

        var renamed = source
        renamed.name = "客厅 NAS"
        bridge.commands.removeAll()
        manager.rebuild(configs: [renamed], queryBudgetMs: 60_000, mountService: nil)

        XCTAssertTrue(manager.provider(for: source.id) === loggedIn,
                      "只改名字却换了实例：等于改个名就掉线，用户还得重新输密码")
        XCTAssertTrue(manager.provider(for: source.id)?.ready == true,
                      "改名把 ready 压掉了，设置页会显示未连接")
        XCTAssertEqual(manager.provider(for: source.id)?.config.name, "客厅 NAS",
                       "实例持有的配置没有跟着改名，重启前一直显示旧名")
        XCTAssertEqual(manager.provider(for: source.id)?.source.name, "客厅 NAS",
                       "结果行的来源徽标读 provider.source，它是构造时的快照，必须一起换")
        XCTAssertFalse(bridge.commands.contains("disconnect"),
                       "改名不许向核心发 disconnect：那会把正在用的会话清掉")
    }

    func testChangedEndpointReplacesProvider() async throws {
        let bridge = HandoffBridge()
        let manager = makeManager(bridge)
        XCTAssertTrue(manager.ensureBridge(resourceDirectory: try makeResourceDirectory()))

        let source = config(id: "AAAA")
        manager.rebuild(configs: [source], queryBudgetMs: 60_000, mountService: nil)
        let loggedIn = try await connectWithNewInstance(manager: manager, config: source)

        var moved = source
        moved.host = "other.example"
        manager.rebuild(configs: [moved], queryBudgetMs: 60_000, mountService: nil)

        XCTAssertFalse(manager.provider(for: source.id) === loggedIn,
                       "主机变了就必须换实例：沿用旧实例等于拿旧会话去连新设备")
        XCTAssertFalse(manager.provider(for: source.id)?.ready == true,
                       "新实例尚未登录，不能沿用旧的 ready")
    }
}
