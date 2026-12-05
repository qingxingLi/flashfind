import XCTest
import CryptoKit
@testable import FlashFindCore

@MainActor
final class NASProviderContractTests: XCTestCase {

    @MainActor private final class ContractBridge: MyNASBridgeTransport {
        var files: [[String: Any]] = []

        func request(_ command: String, sourceID: String, queryID: String,
                     fields: [String: Any], event: (([String: Any]) -> Void)?) async throws -> [String: Any] {
            switch command {
            case "discover":
                return ["event": "capabilities"]
            case "login":
                return ["event": "authState", "state": "scopeReady"]
            case "search":
                event?(["event": "batch", "sourceID": sourceID, "queryID": queryID, "files": files])
                return ["resultState": "completed", "isComplete": true]
            default:
                return ["event": "controlAck"]
            }
        }
    }

    private func row(sourceID: String, path: String, name: String? = nil,
                     fileType: String = "file") -> [String: Any] {
        ["id": "\(sourceID):\(path)", "name": name ?? (path as NSString).lastPathComponent,
         "path": path, "fileType": fileType, "size": 1024, "sourceID": sourceID,
         "sourceName": "NAS", "sourceType": "nas", "isOnline": true, "canOpen": false]
    }

    private var root = ""
    private var path = ""
    private var listeners: [AuthorityListener] = []

    override func setUpWithError() throws {
        root = "/tmp/ff-nas-contract-\(UUID().uuidString.prefix(8))"
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        path = root + "/authority.sock"
    }

    override func tearDown() {
        for listener in listeners { listener.stop() }
        listeners = []
        try? FileManager.default.removeItem(atPath: root)
    }

    private func assemble(sources: [(id: String, files: [[String: Any]])]) async throws
        -> (providers: [NASSearchProvider], link: UnixSocketAuthorityLink) {
        var providers: [NASSearchProvider] = []
        for source in sources {
            let bridge = ContractBridge()
            bridge.files = source.files
            let config = NASSourceConfig(id: source.id, name: "NAS \(source.id)", vendor: .synology,
                                         host: "nas-\(source.id).example", port: 5001, username: "u",
                                         scopes: ["/共享A", "/共享B"])
            providers.append(NASSearchProvider(bridge: bridge, config: config, port: 5001))
        }

        for provider in providers {
            try await provider.discover()
            try await provider.login(account: "u", password: "p")
            XCTAssertTrue(provider.ready, "装配完必须处于就绪态，否则搜索会直接失败")
        }
        let scheduler = SearchScheduler(providers: providers)

        let registry = providers.map { provider in
            AuthoritySource(id: provider.source.id, name: provider.source.name,
                            execution: SourceExecutionHandle(provider: provider, scheduler: scheduler))
        }
        let service = RoutingAuthorityService(
            settings: { AIAccessSettings(isEnabled: true, allowedSources: Set(sources.map(\.id))) },
            sources: { registry })
        let listener = AuthorityListener(path: path, service: service, log: { _ in })
        XCTAssertTrue(listener.start().isListening, "监听没起来")
        listeners.append(listener)
        return (providers, UnixSocketAuthorityLink(path: path))
    }

    private func located(_ outcome: ToolOutcome) throws -> [String: Any] {
        guard case .success(let json) = outcome else {
            XCTFail("不是成功结果：\(outcome)")
            throw NotSuccess()
        }
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    }

    private struct NotSuccess: Error {}

    private func goldenFileID(sourceID: String, relativePath: String) -> String {
        let rel = relativePath.precomposedStringWithCanonicalMapping
        var preimage = Data(sourceID.utf8)
        preimage.append(0x1F)
        preimage.append(contentsOf: Data("path:".utf8))
        preimage.append(contentsOf: Data(rel.utf8))
        let digest = SHA256.hash(data: preimage).map { String(format: "%02x", $0) }.joined()
        return "ff1_" + String(digest.prefix(32))
    }

    func testASharePathKeepsItsShareSegmentThroughTheWholeChain() async throws {
        let sourceID = "src_nas_work"
        let (providers, link) = try await assemble(sources: [(sourceID,
            [row(sourceID: sourceID, path: "/共享A/供应商/报告.xlsx")])])
        let body = try located(await link.call(tool: "locate",
                                               arguments: ToolArguments(["query": .string("报告")])))
        XCTAssertEqual(body["truncated"] as? Bool, false)
        let hits = try XCTUnwrap(body["results"] as? [[String: Any]])
        XCTAssertEqual(hits.count, 1, "fixture 里只有一个名字含「报告」的文件：\(hits)")

        let hit = try XCTUnwrap(hits.first)
        let relative = try XCTUnwrap(hit["relative_path"] as? String)
        XCTAssertEqual(relative, "共享A/供应商/报告.xlsx",
                       "① 前导斜杠剥掉、共享名保留在相对路径里")
        XCTAssertEqual(relative.split(separator: "/").first.map(String.init), "共享A",
                       "⑥ 全链路返回的 relative_path 第一段仍是 share")
        XCTAssertEqual(hit["source_id"] as? String, sourceID)
        XCTAssertEqual(hit["file_id"] as? String,
                       goldenFileID(sourceID: sourceID, relativePath: "共享A/供应商/报告.xlsx"),
                       "① 与独立计算的 golden 一致（source_id = 整台来源 + share 保留）")
    }

    func testTwoSharesUnderTheSameSourceKeepDistinctFileIDs() async throws {
        let sourceID = "src_nas_work"
        let (_, link) = try await assemble(sources: [(sourceID,
            [row(sourceID: sourceID, path: "/共享A/年报.pdf"),
             row(sourceID: sourceID, path: "/共享B/年报.pdf")])])

        let body = try located(await link.call(tool: "locate",
                                               arguments: ToolArguments(["query": .string("年报")])))
        let hits = try XCTUnwrap(body["results"] as? [[String: Any]])
        XCTAssertEqual(hits.count, 2, "两个 share 里各有一个「年报」：\(hits)")

        let relatives = hits.compactMap { $0["relative_path"] as? String }
        XCTAssertEqual(relatives.sorted(), ["共享A/年报.pdf", "共享B/年报.pdf"],
                       "两个 share 的同名文件各保留自己的 share 段")
        let ids = hits.compactMap { $0["file_id"] as? String }
        XCTAssertEqual(Set(ids).count, 2,
                       "② 同一 source_id 下，不同 share 的同名文件必须不同 FileID")
    }

    func testTheSameSharePathUnderDifferentSourceIDsKeepsDistinctFileIDs() async throws {
        let (_, link) = try await assemble(sources: [
            ("src_nas_work", [row(sourceID: "src_nas_work", path: "/共享A/年报.pdf")]),
            ("src_nas_home", [row(sourceID: "src_nas_home", path: "/共享A/年报.pdf")]),
        ])

        let body = try located(await link.call(tool: "locate",
                                               arguments: ToolArguments(["query": .string("年报")])))
        let hits = try XCTUnwrap(body["results"] as? [[String: Any]])
        XCTAssertEqual(hits.count, 2, "两台来源各返回一条：\(hits)")

        let ids = hits.compactMap { $0["file_id"] as? String }
        XCTAssertEqual(Set(ids).count, 2,
                       "③ 相对路径相同、source_id 不同 → 必须不同 FileID")
        XCTAssertEqual(Set(hits.compactMap { $0["source_id"] as? String }),
                       ["src_nas_work", "src_nas_home"])

        XCTAssertEqual(Set(hits.compactMap { $0["relative_path"] as? String }), ["共享A/年报.pdf"])
    }

    func testTheShareRootItselfIsAValidRelativePath() async throws {
        let sourceID = "src_nas_work"
        let (_, link) = try await assemble(sources: [(sourceID,
            [row(sourceID: sourceID, path: "/共享A", name: "共享A", fileType: "folder")])])

        let body = try located(await link.call(
            tool: "locate",
            arguments: ToolArguments(["query": .string("共享A"), "kind": .string("folder")])))
        let hits = try XCTUnwrap(body["results"] as? [[String: Any]])
        XCTAssertEqual(hits.count, 1, "share 根目录本身应作为 folder 返回：\(hits)")

        let hit = try XCTUnwrap(hits.first)
        let relative = try XCTUnwrap(hit["relative_path"] as? String)
        XCTAssertEqual(relative, "共享A", "④ share 根 → 共享A，不能变空")
        XCTAssertFalse(relative.isEmpty)
        XCTAssertEqual(hit["kind"] as? String, "folder")
    }

    func testADotDotRowCrossingSharesIsRejectedNotRepaired() async throws {
        let sourceID = "src_nas_work"
        let (providers, link) = try await assemble(sources: [(sourceID,
            [row(sourceID: sourceID, path: "/共享A/../共享B/年报.pdf")])])

        let provider = try XCTUnwrap(providers.first)
        XCTAssertNil(provider.result(row(sourceID: sourceID, path: "/共享A/../共享B/年报.pdf"),
                                     query: "年报"),
                     "⑤ 含 `..` 的行在 Provider 边界就必须丢弃，不进身份层")

        let body = try located(await link.call(tool: "locate",
                                               arguments: ToolArguments(["query": .string("年报")])))
        let hits = try XCTUnwrap(body["results"] as? [[String: Any]])
        XCTAssertTrue(hits.isEmpty,
                      "不能把 /共享A/../共享B/年报.pdf 修成 共享B/年报.pdf：\(hits)")

        XCTAssertThrowsError(try RelativePath.canonical("/../共享B/年报.pdf"),
                             "越出设备根的 `..` 必须拒绝（escapesSourceRoot）")
    }

    func testAPathOutsideTheAuthorizedScopesIsDropped() async throws {
        let sourceID = "src_nas_work"
        let (providers, link) = try await assemble(sources: [(sourceID,
            [row(sourceID: sourceID, path: "/共享C/年报.pdf")])])

        let provider = try XCTUnwrap(providers.first)
        XCTAssertNil(provider.result(row(sourceID: sourceID, path: "/共享C/年报.pdf"), query: "年报"),
                     "scope 之外的行必须丢弃")

        let body = try located(await link.call(tool: "locate",
                                               arguments: ToolArguments(["query": .string("年报")])))
        XCTAssertTrue(((body["results"] as? [[String: Any]]) ?? []).isEmpty,
                      "未授权共享的结果不能出现在 locate 返回里")
    }
}
