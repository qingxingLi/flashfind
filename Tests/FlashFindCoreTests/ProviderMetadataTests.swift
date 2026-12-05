import XCTest
@testable import FlashFindCore

@MainActor
final class ProviderMetadataTests: XCTestCase {


    private var sandbox: URL!

    override func setUpWithError() throws {
        sandbox = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("ff2-prov-meta-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: sandbox)
    }

    func testLocalMetadataComesFromTheRealFile() async throws {
        let file = sandbox.appendingPathComponent("预算 2026.xlsx")
        try Data(count: 4096).write(to: file)
        let provider = LocalSearchProvider()
        let path = String(file.path.dropFirst())

        guard case .found(let metadata) = await provider.metadata(canonicalRelativePath: path) else {
            return XCTFail("真文件必须是 found")
        }
        XCTAssertEqual(metadata.kind, .file)
        XCTAssertEqual(metadata.sizeBytes, 4096)
        XCTAssertNotNil(metadata.modified)
        XCTAssertEqual(metadata.name, "预算 2026.xlsx")
    }

    func testAnEmptyLocalFileReportsZero() async throws {
        let file = sandbox.appendingPathComponent("空.txt")
        try Data().write(to: file)
        let provider = LocalSearchProvider()

        guard case .found(let metadata) = await provider.metadata(
            canonicalRelativePath: String(file.path.dropFirst())) else {
            return XCTFail("空文件也是存在的")
        }
        XCTAssertEqual(metadata.sizeBytes, 0)
        XCTAssertEqual(metadata.kind, .file)
    }

    func testALocalFolderHasNoSize() async throws {
        let folder = sandbox.appendingPathComponent("项目")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let provider = LocalSearchProvider()

        guard case .found(let metadata) = await provider.metadata(
            canonicalRelativePath: String(folder.path.dropFirst())) else {
            return XCTFail("目录也是存在的")
        }
        XCTAssertEqual(metadata.kind, .folder)
        XCTAssertNil(metadata.sizeBytes, "目录不该给一个看着像文件大小的数字")
        XCTAssertNotNil(metadata.modified)
    }

    func testAMissingLocalFileIsNotFound() async throws {
        let provider = LocalSearchProvider()
        let outcome = await provider.metadata(canonicalRelativePath: "不存在/没有这个文件.pdf")
        XCTAssertEqual(outcome, .notFound)
    }


    @MainActor private final class MetadataBridge: MyNASBridgeTransport {
        var files: [[String: Any]] = []
        private(set) var listed: [String] = []

        func request(_ command: String, sourceID: String, queryID: String,
                     fields: [String: Any], event: (([String: Any]) -> Void)?) async throws -> [String: Any] {
            switch command {
            case "discover":
                return ["event": "capabilities"]
            case "login":
                return ["event": "authState", "state": "scopeReady"]
            case "list":
                listed.append((fields["path"] as? String) ?? "")
                return ["event": "batch", "files": files]
            default:
                return ["event": "controlAck"]
            }
        }
    }

    private func nasProvider(files: [[String: Any]],
                             bridgeOut: MetadataBridge) -> NASSearchProvider {
        let config = NASSourceConfig(id: "src_nas_work", name: "Work NAS", vendor: .synology,
                                     host: "nas-work.example", port: 5001, username: "u",
                                     scopes: ["/共享A"])
        bridgeOut.files = files
        return NASSearchProvider(bridge: bridgeOut, config: config, port: 5001)
    }

    private func row(name: String, path: String, fileType: String = "file",
                     size: Int? = 1024, modified: String? = nil) -> [String: Any] {
        var entry: [String: Any] = ["id": "src_nas_work:" + path, "name": name, "path": path,
                                    "fileType": fileType, "sourceID": "src_nas_work",
                                    "sourceName": "Work NAS", "sourceType": "nas"]
        if let size { entry["size"] = size } else { entry["size"] = NSNull() }
        if let modified { entry["modifiedDate"] = modified }
        return entry
    }

    func testNasMetadataPicksTheExactEntry() async throws {
        let bridge = MetadataBridge()
        let provider = nasProvider(files: [
            row(name: "预算.xlsx", path: "/共享A/预算.xlsx"),
            row(name: "旧预算.xlsx", path: "/共享A/旧预算.xlsx"),
            row(name: "目录", path: "/共享A/目录", fileType: "folder", size: nil),
        ], bridgeOut: bridge)
        try await provider.discover()
        try await provider.login(account: "u", password: "p")

        guard case .found(let metadata) = await provider.metadata(
            canonicalRelativePath: "共享A/预算.xlsx") else {
            return XCTFail("目录里明明有这一条")
        }
        XCTAssertEqual(metadata.name, "预算.xlsx")
        XCTAssertEqual(metadata.kind, .file)
        XCTAssertEqual(metadata.sizeBytes, 1024)
        XCTAssertEqual(bridge.listed, ["/共享A"])
    }

    func testTheRootListingUsesSlash() async throws {
        let bridge = MetadataBridge()
        let provider = nasProvider(files: [row(name: "共享A", path: "/共享A", fileType: "folder")],
                                   bridgeOut: bridge)
        try await provider.discover()
        try await provider.login(account: "u", password: "p")

        _ = await provider.metadata(canonicalRelativePath: "共享A")
        XCTAssertEqual(bridge.listed, ["/"])
    }

    func testAMissingEntryIsNotFound() async throws {
        let bridge = MetadataBridge()
        let provider = nasProvider(files: [row(name: "别的文件.pdf", path: "/共享A/别的文件.pdf")],
                                   bridgeOut: bridge)
        try await provider.discover()
        try await provider.login(account: "u", password: "p")

        let outcome = await provider.metadata(canonicalRelativePath: "共享A/没有这个.pdf")
        XCTAssertEqual(outcome, .notFound, "父目录列出来了、里面没有 = 这个文件不在了")
    }

    func testCaseIsSignificantSoThereIsNoFuzzyMatch() async throws {
        let bridge = MetadataBridge()
        let provider = nasProvider(files: [row(name: "Report.pdf", path: "/共享A/Report.pdf")],
                                   bridgeOut: bridge)
        try await provider.discover()
        try await provider.login(account: "u", password: "p")

        let outcome = await provider.metadata(canonicalRelativePath: "共享A/report.pdf")
        XCTAssertEqual(outcome, .notFound, "大小写不同的名字不许匹配上")
    }

    func testAPrefixIsNotAMatch() async throws {
        let bridge = MetadataBridge()
        let provider = nasProvider(files: [row(name: "预算.xlsx.bak", path: "/共享A/预算.xlsx.bak")],
                                   bridgeOut: bridge)
        try await provider.discover()
        try await provider.login(account: "u", password: "p")

        let outcome = await provider.metadata(canonicalRelativePath: "共享A/预算.xlsx")
        XCTAssertEqual(outcome, .notFound, "前缀相同的名字不许匹配上")
    }

    func testTheDeviceMayReturnEitherUnicodeForm() async throws {
        let nfc = "café.txt"
        let nfd = nfc.decomposedStringWithCanonicalMapping
        XCTAssertNotEqual(nfc.utf8.count, nfd.utf8.count, "这个用例依赖两种形态真的不同")

        let bridge = MetadataBridge()
        let provider = nasProvider(files: [row(name: nfd, path: "/共享A/" + nfd)], bridgeOut: bridge)
        try await provider.discover()
        try await provider.login(account: "u", password: "p")

        guard case .found(let metadata) = await provider.metadata(
            canonicalRelativePath: "共享A/" + nfc) else {
            return XCTFail("NFD 与 NFC 是同一个文件，必须命中")
        }
        XCTAssertEqual(metadata.name, nfd)
    }

    func testADeviceThatGivesNoSizeYieldsNil() async throws {
        let bridge = MetadataBridge()
        let provider = nasProvider(files: [row(name: "空.txt", path: "/共享A/空.txt", size: nil)],
                                   bridgeOut: bridge)
        try await provider.discover()
        try await provider.login(account: "u", password: "p")

        guard case .found(let metadata) = await provider.metadata(
            canonicalRelativePath: "共享A/空.txt") else {
            return XCTFail("文件在")
        }
        XCTAssertNil(metadata.sizeBytes, "设备没给大小必须是 nil，不能折成 0")
    }

    func testADisconnectedSourceIsUnavailableNotNotFound() async throws {
        let bridge = MetadataBridge()
        let provider = nasProvider(files: [], bridgeOut: bridge)
        let outcome = await provider.metadata(canonicalRelativePath: "共享A/预算.xlsx")
        XCTAssertEqual(outcome, .unavailable)
        XCTAssertTrue(bridge.listed.isEmpty, "没连上就不该发请求：\(bridge.listed)")
    }
}
