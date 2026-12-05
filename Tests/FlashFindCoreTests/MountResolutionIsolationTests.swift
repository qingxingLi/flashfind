import XCTest
@testable import FlashFindCore

@MainActor
final class MountResolutionIsolationTests: XCTestCase {


    private final class StubBridge: MyNASBridgeTransport {
        func request(_ command: String, sourceID: String, queryID: String,
                     fields: [String: Any], event: (([String: Any]) -> Void)?) async throws -> [String: Any] {
            switch command {
            case "discover": return ["event": "capabilities"]
            case "login": return ["event": "authState", "state": "scopeReady", "isManager": false]
            case "selectScope": return ["event": "scopeState", "state": "scopeReady", "scopes": ["/A0002"]]
            default: return [:]
            }
        }
    }

    private var tempRoot: URL!

    override func setUp() {
        super.setUp()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("ff2-mount-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("共享 挂载点", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let tempRoot { try? FileManager.default.removeItem(at: tempRoot) }
        tempRoot = nil
        super.tearDown()
    }

    private func provider(vendor: NASSourceConfig.Vendor = .openlist,
                          host: String = "openlist.example.invalid",
                          port: Int = 443) async throws -> NASSearchProvider {
        let subject = NASSearchProvider(
            bridge: StubBridge(),
            config: NASSourceConfig(vendor: vendor, host: host, port: port,
                                    username: "tester", scopes: ["/A0002"]),
            port: port)
        try await subject.login(account: "tester", password: "p")
        _ = try await subject.selectScopes(["/A0002"])
        return subject
    }

    private func matchingMount(host: String = "openlist.example.invalid") throws -> SMBMountCandidate {
        let target = tempRoot.appendingPathComponent("体系审核", isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        return try XCTUnwrap(SMBMountCandidate.parse(origin: "//\(host)/A0002", mountPath: tempRoot.path),
                             "前置：临时目录应当能构成一条合法挂载候选")
    }

    private func payload(sourceID: String, path: String, kind: String = "folder",
                         target: [String: Any]? = nil) -> [String: Any] {
        var m: [String: Any] = ["id": "1:" + path, "name": (path as NSString).lastPathComponent,
                                "path": path, "fileType": kind, "sourceID": sourceID]
        if let target { m["openTarget"] = target }
        return m
    }

    private let webPath = "/A0002/体系审核"
    private var webURLText: String { "https://openlist.example.invalid/A0002/%E4%BD%93%E7%B3%BB%E5%AE%A1%E6%A0%B8" }


    func testWebRowIsNeverRewrittenByMatchingSMBMount() async throws {
        let p = try await provider()
        let mount = try matchingMount()
        let webRow = try XCTUnwrap(p.result(payload(
            sourceID: p.source.id, path: webPath,
            target: ["kind": "webLocation", "url": webURLText])))
        XCTAssertEqual(webRow.openTarget, .webURL(URL(string: webURLText)!), "前置：网页目标应当已写入")

        XCTAssertNoThrow(try p.resolve(webRow, in: [mount]),
                         "前置：这条挂载候选对同一路径确实能解析出文件，排除「解析不出来所以没改写」")

        let localized = NASSearchProvider.localizedRows([webRow], mounts: [mount],
                                                        exposesSMBShares: true,
                                                        resolve: { try p.resolve($0, in: [mount]) })
        XCTAssertTrue(localized.isEmpty, "网页行必须整条排除在 SMB 解析之外，实际被改写：\(localized)")
        XCTAssertEqual(webRow.openTarget, .webURL(URL(string: webURLText)!), "网页目标被改写成了挂载目标")
        XCTAssertNil(webRow.localURL, "网页行不该被写 localURL")
    }

    func testSMBRowsInTheSameBatchAreStillLocalized() async throws {
        let p = try await provider(vendor: .synology, host: "nas.example.invalid", port: 5001)
        let mount = try matchingMount(host: "nas.example.invalid")
        let webRow = try XCTUnwrap(p.result(payload(
            sourceID: p.source.id, path: webPath,
            target: ["kind": "webLocation", "url": "https://nas.example.invalid:5001/A0002/%E4%BD%93%E7%B3%BB%E5%AE%A1%E6%A0%B8"])))
        let smbRow = try XCTUnwrap(p.result(payload(
            sourceID: p.source.id, path: webPath,
            target: ["kind": "smbLocation", "host": "nas.example.invalid",
                     "share": "A0002", "relativeSegments": ["体系审核"]])))

        let localized = NASSearchProvider.localizedRows([webRow, smbRow], mounts: [mount],
                                                        exposesSMBShares: true,
                                                        resolve: { try p.resolve($0, in: [mount]) })
        XCTAssertEqual(localized.count, 1, "只应补全那一条 SMB 行")
        guard let only = localized.first else { return XCTFail("SMB 行没有被补全，群晖链路被修坏了") }
        XCTAssertEqual(only.id, smbRow.id)
        XCTAssertNotNil(only.localURL)
        guard case .mountedFile = only.openTarget else {
            return XCTFail("SMB 行应变成 mountedFile，实际：\(only.openTarget)")
        }
        XCTAssertTrue(only.canOpen)
    }

    func testSourceWithoutSMBExposureNeverFallsBackToMounting() async throws {
        let p = try await provider()
        let mount = try matchingMount()
        let bare = try XCTUnwrap(p.result(payload(sourceID: p.source.id, path: webPath)))
        XCTAssertEqual(bare.openTarget, .unavailable, "前置：没有网页目标时应停在 unavailable")

        let localized = NASSearchProvider.localizedRows([bare], mounts: [mount],
                                                        exposesSMBShares: false,
                                                        resolve: { try p.resolve($0, in: [mount]) })
        XCTAssertTrue(localized.isEmpty, "没有 SMB 的来源不许退化成挂载")
        XCTAssertNil(bare.localURL)
        XCTAssertEqual(bare.openTarget, .unavailable)
    }

    func testSMBExposedSourceStillLocalizesRowsWithoutWebTarget() async throws {
        let p = try await provider(vendor: .synology, host: "nas.example.invalid", port: 5001)
        let mount = try matchingMount(host: "nas.example.invalid")
        let bare = try XCTUnwrap(p.result(payload(sourceID: p.source.id, path: webPath)))
        let localized = NASSearchProvider.localizedRows([bare], mounts: [mount],
                                                        exposesSMBShares: true,
                                                        resolve: { try p.resolve($0, in: [mount]) })
        XCTAssertEqual(localized.count, 1, "没有网页目标、来源挂 SMB 时仍应补本地路径")
    }

    func testNoMountsMeansNoResolutionWork() async throws {
        let p = try await provider()
        let row = try XCTUnwrap(p.result(payload(sourceID: p.source.id, path: webPath)))
        var calls = 0
        let localized = NASSearchProvider.localizedRows([row], mounts: [], exposesSMBShares: true,
                                                        resolve: { _ in calls += 1; return URL(fileURLWithPath: "/tmp/x") })
        XCTAssertTrue(localized.isEmpty)
        XCTAssertEqual(calls, 0, "没有候选时不该逐行尝试解析")
    }

    func testVerifiedFileURLRefusesToMountForWebOnlySource() async throws {
        let p = try await provider()
        let row = try XCTUnwrap(p.result(payload(sourceID: p.source.id, path: webPath)))
        do {
            _ = try await p.verifiedFileURL(row)
            XCTFail("只走网页的来源不该走到挂载解析")
        } catch {
            XCTAssertTrue((error as? LocalizedError)?.errorDescription?.contains("网页上") == true,
                          "错误应说清「在网页上」，实际：\(String(describing: error))")
        }
        do {
            _ = try p.verifiedFileURLWithoutMounting(row)
            XCTFail("只走网页的来源不该读挂载表")
        } catch {
            XCTAssertTrue((error as? LocalizedError)?.errorDescription?.contains("网页上") == true,
                          "实际：\(String(describing: error))")
        }
    }

    func testVendorSMBExposureMatchesTheAdapterContract() {
        XCTAssertFalse(NASSourceConfig.Vendor.openlist.exposesSMBShares,
                       "OpenList 的存储不是 SMB 共享（对齐 adapter_contract.dart / openlist.dart:108）")
        XCTAssertTrue(NASSourceConfig.Vendor.synology.exposesSMBShares)
        XCTAssertTrue(NASSourceConfig.Vendor.webdav.exposesSMBShares)
        XCTAssertTrue(NASLocator.empty.exposesSMBShares, "默认应当是 true，避免旧调用点被误伤")
    }
}
