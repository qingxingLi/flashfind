import XCTest
import CryptoKit
@testable import FlashFindCore

@MainActor
final class RealNASE2ETests: XCTestCase {

    private struct Environment {
        let host: String
        let port: Int
        let user: String
        let password: String
        let scope: String
        let query: String
        let expectedRelative: String

        static func fromProcess() -> Environment? {
            let env = ProcessInfo.processInfo.environment
            func value(_ key: String) -> String? {
                guard let raw = env[key]?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !raw.isEmpty else { return nil }
                return raw
            }
            guard let host = value("FLASHFIND_E2E_NAS_HOST"),
                  let user = value("FLASHFIND_E2E_NAS_USER"),
                  let password = value("FLASHFIND_E2E_NAS_PASSWORD"),
                  let scope = value("FLASHFIND_E2E_NAS_SCOPE"),
                  let query = value("FLASHFIND_E2E_NAS_QUERY"),
                  let expected = value("FLASHFIND_E2E_NAS_EXPECT_RELATIVE") else { return nil }
            let port = Int(value("FLASHFIND_E2E_NAS_PORT") ?? "5001") ?? 5001
            return Environment(host: host, port: port, user: user, password: password,
                               scope: scope.hasPrefix("/") ? scope : "/" + scope,
                               query: query, expectedRelative: expected)
        }

        var shareName: String {
            String(scope.dropFirst()).split(separator: "/").first.map(String.init) ?? ""
        }
    }

    private func environment() throws -> Environment {
        guard let env = Environment.fromProcess() else {
            throw XCTSkip("未配置真机 NAS 环境变量（FLASHFIND_E2E_NAS_*），跳过真机端到端")
        }
        return env
    }

    private func coreResourceRoot() -> URL? {
        if let path = ProcessInfo.processInfo.environment["FF_MYNAS_RESOURCE_ROOT"] {
            return URL(fileURLWithPath: path)
        }
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/MyNAS")
        guard FileManager.default.fileExists(atPath: root.appendingPathComponent("bin/mynas-core").path) else {
            return nil
        }
        return root
    }

    private func goldenFileID(sourceID: String, relativePath: String) -> String {
        let rel = relativePath.precomposedStringWithCanonicalMapping
        var preimage = Data(sourceID.utf8)
        preimage.append(0x1F)
        preimage.append(contentsOf: Data("path:".utf8))
        preimage.append(contentsOf: Data(rel.utf8))
        let digest = SHA256.hash(data: preimage).map { String(format: "%02x", $0) }.joined()
        return "ff1_" + String(digest.prefix(32))
    }

    private func located(_ outcome: ToolOutcome) throws -> [String: Any] {
        guard case .success(let json) = outcome else {
            XCTFail("不是成功结果：\(outcome)")
            throw NotSuccess()
        }
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    }

    private struct NotSuccess: Error {}

    private struct Session {
        let provider: NASSearchProvider
        let scheduler: SearchScheduler
        let registry: [AuthoritySource]

        let store: FileReferenceStore
        let sourceID: String
        let socketPath: String
        let bridge: MyNASProcessBridge

        let events: () -> [[String: Any]]
    }

    private final class ListenerBox {
        var listener: AuthorityListener?
        func stop() { listener?.stop(); listener = nil }
    }

    private func withRealNAS(_ body: (Environment, Session, ListenerBox) async throws -> Void) async throws {
        let env = try environment()
        guard let root = coreResourceRoot() else {
            throw XCTSkip("缺少已编译的 MyNAS 核心，先跑 scripts/build.sh core")
        }

        let sourceID = "src_e2e_nas"

        let scratch = URL(fileURLWithPath: "/private/tmp")
            .appendingPathComponent("ff2-e2e-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        let socketRoot = URL(fileURLWithPath: "/private/tmp")
            .appendingPathComponent("ff2-e2e-sock-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: socketRoot, withIntermediateDirectories: true)
        let socketPath = socketRoot.appendingPathComponent("authority.sock").path

        let bridge = MyNASProcessBridge(executable: root.appendingPathComponent("bin/mynas-core"),
                                        stateDirectory: scratch)

        var protocolEvents: [[String: Any]] = []
        bridge.observeProtocol = { protocolEvents.append($0) }

        var store: FileReferenceStore?
        let box = ListenerBox()
        defer {
            box.stop()
            bridge.shutdown()
            store?.close()
            try? FileManager.default.removeItem(at: scratch)
            try? FileManager.default.removeItem(at: socketRoot)
        }

        let config = NASSourceConfig(id: sourceID, name: "E2E NAS", vendor: .synology,
                                     host: env.host, port: env.port, username: env.user,
                                     scopes: [env.scope])
        let provider = NASSearchProvider(bridge: bridge, config: config, port: env.port)

        provider.queryBudgetMs = 60_000
        provider.requestBudgetMs = 30_000

        let discovered = try await provider.discover()
        if let candidate = discovered["candidate"] as? [String: Any] {
            let candidateID = try XCTUnwrap(candidate["candidateID"] as? String,
                                            "要求确认证书但没有 candidateID：\(candidate)")
            let sha256 = try XCTUnwrap(candidate["sha256"] as? String,
                                       "要求确认证书但没有 sha256：\(candidate)")
            let expired = (candidate["expired"] as? Bool) ?? false

            if expired {
                XCTAssertNotNil(candidate["validUntil"] as? String,
                                "过期证书必须能报出有效期：\(candidate)")
            }
            let trusted = try await provider.confirmTrust(
                candidateID: candidateID, sha256: sha256, allowExpired: expired)
            XCTAssertEqual(trusted["state"] as? String, "confirmed",
                           "确权后核心应回 trustState/confirmed：\(trusted)")
        }

        try await provider.login(account: env.user, password: env.password)
        let shares = try await provider.loadShares()

        XCTAssertTrue(shares.contains(env.scope),
                      "账号看不到共享「\(env.scope)」（可见：\(shares)）")
        let bound = try await provider.selectScopes([env.scope])
        XCTAssertTrue(bound, "selectScope 未成功：\(env.scope)")
        XCTAssertTrue(provider.ready, "绑定范围后必须就绪，否则搜索会走 source_unavailable")

        let scheduler = SearchScheduler(providers: [provider])
        let registry = [AuthoritySource(id: provider.source.id, name: provider.source.name,
                                        execution: SourceExecutionHandle(provider: provider,
                                                                         scheduler: scheduler))]
        let referenceStore = try FileReferenceStore(
            url: scratch.appendingPathComponent("ai-file-reference.sqlite"))
        store = referenceStore

        let session = Session(provider: provider, scheduler: scheduler, registry: registry,
                              store: referenceStore, sourceID: sourceID, socketPath: socketPath,
                              bridge: bridge, events: { protocolEvents })
        try await body(env, session, box)

        _ = try? await bridge.command("disconnect", sourceID: sourceID)
    }

    private func service(for session: Session) -> RoutingAuthorityService {
        RoutingAuthorityService(
            settings: { AIAccessSettings(isEnabled: true, allowedSources: [session.sourceID]) },
            sources: { session.registry },
            referenceStore: session.store)
    }

    func testLocateAgainstRealNASReturnsShareQualifiedRelativePath() async throws {
        try await withRealNAS { env, session, box in

            let authority = AuthorityListener(path: session.socketPath,
                                              service: service(for: session),
                                              log: { _ in })
            XCTAssertTrue(authority.start().isListening, "监听没起来")
            box.listener = authority

            let link = UnixSocketAuthorityLink(path: session.socketPath)
            let outcome = await link.call(tool: "locate",
                                          arguments: ToolArguments(["query": .string(env.query),
                                                                    "limit": .integer(10)]))
            let body = try located(outcome)
            let hits = try XCTUnwrap(body["results"] as? [[String: Any]],
                                     "locate 没有 results 字段：\(body)")

            guard let hit = hits.first(where: { ($0["relative_path"] as? String) == env.expectedRelative }) else {
                XCTFail("真机 locate「\(env.query)」没命中期望路径「\(env.expectedRelative)」；"
                        + "实际 \(hits.count) 条：\(hits.map { $0["relative_path"] ?? "?" })"
                        + "\n协议事件尾部：\(session.events().suffix(5))")
                return
            }

            let relative = try XCTUnwrap(hit["relative_path"] as? String)
            XCTAssertEqual(relative, env.expectedRelative)
            XCTAssertFalse(relative.hasPrefix("/"), "relative_path 不许带前导斜杠：\(relative)")
            XCTAssertEqual(relative.split(separator: "/").first.map(String.init), env.shareName,
                           "① 共享名必须保留在相对路径第一段（这是 6.3b-3 的拍板语义）")
            XCTAssertEqual(hit["source_id"] as? String, session.sourceID)
            XCTAssertEqual(hit["file_id"] as? String,
                           goldenFileID(sourceID: session.sourceID, relativePath: env.expectedRelative),
                           "真机 file_id 必须等于独立计算的 golden（source_id = 整台来源 + share 保留）")
            XCTAssertEqual(body["truncated"] as? Bool, false, "单个命中不该被截断")

            print("REAL-NAS-E2E ok · scope=\(env.shareName) · hits=\(hits.count) "
                  + "· relative=\(relative) · file_id=\(hit["file_id"] as? String ?? "?") "
                  + "· truncated=\(body["truncated"] as? Bool ?? false)")
        }
    }

    func testGetMetadataAgainstRealNASReadsTheFileThroughTheFrozenHandle() async throws {
        try await withRealNAS { env, session, box in
            let authority = AuthorityListener(path: session.socketPath,
                                              service: service(for: session),
                                              log: { _ in })
            XCTAssertTrue(authority.start().isListening, "监听没起来")
            box.listener = authority

            let link = UnixSocketAuthorityLink(path: session.socketPath)

            let locatedOutcome = await link.call(
                tool: "locate",
                arguments: ToolArguments(["query": .string(env.query),
                                          "limit": .integer(10)]))
            let locatedBody = try located(locatedOutcome)
            let hits = try XCTUnwrap(locatedBody["results"] as? [[String: Any]],
                                     "locate 没有 results 字段：\(locatedBody)")
            guard let hit = hits.first(where: { ($0["relative_path"] as? String) == env.expectedRelative }) else {
                XCTFail("真机 locate 没命中「\(env.expectedRelative)」；实际 \(hits.count) 条："
                        + "\(hits.map { $0["relative_path"] ?? "?" })"
                        + "\n协议事件尾部：\(session.events().suffix(5))")
                return
            }
            let presentID = try XCTUnwrap(hit["file_id"] as? String)

            let metadataOutcome = await link.call(
                tool: "get_metadata",
                arguments: ToolArguments(["file_id": .string(presentID)]))
            guard case .success(let json) = metadataOutcome else {
                XCTFail("真机 get_metadata 失败了：\(metadataOutcome)"
                        + "\n协议事件尾部：\(session.events().suffix(5))")
                return
            }
            let payload = try XCTUnwrap(
                JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])

            let expectedKeys: Set<String> = ["file_id", "source_id", "name", "kind",
                                             "relative_path", "size_bytes", "modified"]
            XCTAssertEqual(Set(payload.keys), expectedKeys,
                           "get_metadata 出参必须是七字段闭集：\(payload.keys.sorted())")
            XCTAssertNil(payload["absolute_path"],
                         "★ §4.12：1.1.2 MCP 不输出 synthetic absolute_path")
            XCTAssertEqual(payload["file_id"] as? String, presentID)
            XCTAssertEqual(payload["source_id"] as? String, session.sourceID)
            XCTAssertEqual(payload["relative_path"] as? String, env.expectedRelative)
            let kind = try XCTUnwrap(payload["kind"] as? String, "kind 必须是字符串：\(payload)")
            XCTAssertFalse(kind.isEmpty, "kind 不许为空：\(payload)")
            let name = try XCTUnwrap(payload["name"] as? String, "name 必须是字符串：\(payload)")
            XCTAssertEqual(name, (env.expectedRelative as NSString).lastPathComponent,
                           "name 必须是路径的最后一段：\(payload)")

            XCTAssertNotNil(payload["size_bytes"],
                            "size_bytes 键必须存在（未知时是 null，不是不出现）：\(payload)")
            XCTAssertNotNil(payload["modified"],
                            "modified 键必须存在（未知时是 null，不是不出现）：\(payload)")

            let directory = (env.expectedRelative as NSString).deletingLastPathComponent
            let missingName = "ff2-missing-\(UUID().uuidString.prefix(8)).bin"
            let missingRelative = directory.isEmpty ? missingName : directory + "/" + missingName
            let missingID = try FileID.make(sourceID: session.sourceID,
                                            canonicalRelativePath: missingRelative)
            try session.store.register(FileReference(fileID: missingID,
                                                     sourceID: session.sourceID,
                                                     canonicalRelativePath: missingRelative))

            let missingOutcome = await link.call(
                tool: "get_metadata",
                arguments: ToolArguments(["file_id": .string(missingID.value)]))
            guard case .failure(let code, let message) = missingOutcome else {
                XCTFail("不存在的名字必须失败，却成功了：\(missingOutcome)")
                return
            }
            XCTAssertEqual(code, "file_not_found",
                           "来源可用、文件不在 → file_not_found（不是 source_unavailable）：\(message)")

            print("REAL-NAS-E2E metadata ok · present=\(env.expectedRelative) "
                  + "· kind=\(kind) · size_bytes=\(payload["size_bytes"].map { "\($0)" } ?? "nil") "
                  + "· modified=\(payload["modified"].map { "\($0)" } ?? "nil") "
                  + "· absent=\(missingRelative) → \(code)")
        }
    }
}
