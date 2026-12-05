import XCTest
@testable import FlashFindCore

@MainActor
final class OpenTargetWebTests: XCTestCase {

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

    private func provider(host: String = "openlist.example.invalid", port: Int = 443,
                          plainHTTP: Bool = false) async throws -> NASSearchProvider {
        var config = NASSourceConfig(vendor: .openlist, host: host, port: port,
                                     username: "tester", scopes: ["/A0002"])
        config.usePlainHTTP = plainHTTP
        let subject = NASSearchProvider(bridge: StubBridge(), config: config, port: port)
        try await subject.login(account: "tester", password: "p")
        _ = try await subject.selectScopes(["/A0002"])
        XCTAssertTrue(subject.ready, "前置：应已就绪")
        return subject
    }

    private func payload(sourceID: String, path: String = "/A0002/体系审核",
                         target: [String: Any]? = nil) -> [String: Any] {
        var m: [String: Any] = ["id": "1:" + path, "name": (path as NSString).lastPathComponent,
                                "path": path, "fileType": "folder",
                                "sourceID": sourceID, "canOpen": true]
        if let target { m["openTarget"] = target }
        return m
    }

    private func web(_ url: String) -> [String: Any] { ["kind": "webLocation", "url": url] }

    func testValidWebTargetIsAcceptedAndOpenable() async throws {
        let p = try await provider()
        let url = "https://openlist.example.invalid/A0002/%E4%BD%93%E7%B3%BB%E5%AE%A1%E6%A0%B8"
        let row = try XCTUnwrap(p.result(payload(sourceID: p.source.id, target: web(url))))
        XCTAssertEqual(row.openTarget, .webURL(URL(string: url)!))
        XCTAssertTrue(row.hasWebOpenTarget, "视图层据此切换右键菜单")
        XCTAssertTrue(row.canOpen, "网页目标已指向确切路径，不需要先挂载")
    }

    func testDecodedPathMustEqualResultPath() async throws {
        let p = try await provider()
        let path = "/A0002/报告 100% #1?.pdf"
        let url = "https://openlist.example.invalid/A0002/%E6%8A%A5%E5%91%8A%20100%25%20%231%3F.pdf"
        let row = try XCTUnwrap(p.result(payload(sourceID: p.source.id, path: path,
                                                 target: web(url))))
        XCTAssertEqual(row.openTarget, .webURL(URL(string: url)!),
                       "编码正确时必须放行，否则特殊字符路径点不开")
    }

    func testForeignHostIsRejected() async throws {
        let p = try await provider()
        let row = try XCTUnwrap(p.result(payload(
            sourceID: p.source.id,
            target: web("https://evil.example/A0002/%E4%BD%93%E7%B3%BB%E5%AE%A1%E6%A0%B8"))))
        XCTAssertEqual(row.openTarget, .unavailable, "跨源地址必须拒绝")
        XCTAssertFalse(row.hasWebOpenTarget)
    }

    func testPathMismatchIsRejected() async throws {
        let p = try await provider()
        let row = try XCTUnwrap(p.result(payload(
            sourceID: p.source.id,
            target: web("https://openlist.example.invalid/A0002/%E5%85%B6%E4%BB%96"))))
        XCTAssertEqual(row.openTarget, .unavailable, "路径与结果不一致必须拒绝")
    }

    func testFileSchemeIsRejected() async throws {
        let p = try await provider()
        let row = try XCTUnwrap(p.result(payload(
            sourceID: p.source.id, target: web("file:///etc/passwd"))))
        XCTAssertEqual(row.openTarget, .unavailable, "只接受 http/https")
    }

    func testQueryStringIsRejected() async throws {
        let p = try await provider()
        let row = try XCTUnwrap(p.result(payload(
            sourceID: p.source.id,
            target: web("https://openlist.example.invalid/A0002/%E4%BD%93%E7%B3%BB%E5%AE%A1%E6%A0%B8?token=abc"))))
        XCTAssertEqual(row.openTarget, .unavailable, "不许带查询串")
    }

    func testUserInfoIsRejected() async throws {
        let p = try await provider()
        let row = try XCTUnwrap(p.result(payload(
            sourceID: p.source.id,
            target: web("https://user:pass@openlist.example.invalid/A0002/%E4%BD%93%E7%B3%BB%E5%AE%A1%E6%A0%B8"))))
        XCTAssertEqual(row.openTarget, .unavailable, "不许带 user@ 凭据")
    }

    func testSameHostDifferentPortIsRejected() async throws {
        let p = try await provider(port: 443)
        let row = try XCTUnwrap(p.result(payload(
            sourceID: p.source.id,
            target: web("https://openlist.example.invalid:8443/A0002/%E4%BD%93%E7%B3%BB%E5%AE%A1%E6%A0%B8"))))
        XCTAssertEqual(row.openTarget, .unavailable, "同主机不同端口必须拒绝")
    }

    func testHTTPSDowngradedToHTTPIsRejected() async throws {
        let p = try await provider(port: 443)
        let row = try XCTUnwrap(p.result(payload(
            sourceID: p.source.id,
            target: web("http://openlist.example.invalid/A0002/%E4%BD%93%E7%B3%BB%E5%AE%A1%E6%A0%B8"))))
        XCTAssertEqual(row.openTarget, .unavailable, "HTTPS 来源不许接受 HTTP 目标")
    }

    func testCustomPortIsAcceptedWhenItMatchesTheConnection() async throws {
        let p = try await provider(port: 5244)
        let url = "https://openlist.example.invalid:5244/A0002/%E4%BD%93%E7%B3%BB%E5%AE%A1%E6%A0%B8"
        let row = try XCTUnwrap(p.result(payload(sourceID: p.source.id, target: web(url))))
        XCTAssertEqual(row.openTarget, .webURL(URL(string: url)!), "自定义端口同源必须放行")
    }

    func testOmittedDefaultPortMatchesExplicitDefaultPort() async throws {
        let p = try await provider(port: 80, plainHTTP: true)
        let url = "http://openlist.example.invalid/A0002/%E4%BD%93%E7%B3%BB%E5%AE%A1%E6%A0%B8"
        let row = try XCTUnwrap(p.result(payload(sourceID: p.source.id, target: web(url))))
        XCTAssertEqual(row.openTarget, .webURL(URL(string: url)!), "省略的默认端口应与显式端口等价")
    }

    func testPlainHTTPSourceRejectsHTTPSUpgradeTo443() async throws {
        let p = try await provider(port: 80, plainHTTP: true)
        let row = try XCTUnwrap(p.result(payload(
            sourceID: p.source.id,
            target: web("https://openlist.example.invalid/A0002/%E4%BD%93%E7%B3%BB%E5%AE%A1%E6%A0%B8"))))
        XCTAssertEqual(row.openTarget, .unavailable, "协议不同即不同源，即使「看起来更安全」")
    }

    func testSMBTargetStillWinsForDevicesThatProvideIt() async throws {
        let p = try await provider(host: "nas.example.invalid")
        let row = try XCTUnwrap(p.result(payload(
            sourceID: p.source.id,
            target: ["kind": "smbLocation", "host": "nas.example.invalid",
                     "share": "A0002", "relativeSegments": ["体系审核"]])))
        guard case .smbLocation(let url) = row.openTarget else {
            return XCTFail("SMB 行仍应得到 smbLocation，实际：\(row.openTarget)")
        }
        XCTAssertEqual(url.scheme, "smb")
        XCTAssertFalse(row.hasWebOpenTarget)
        XCTAssertFalse(row.canOpen, "SMB 行必须等挂载核对后才能说 canOpen")
    }
}

@MainActor
final class FnosOpenTargetTests: XCTestCase {

    private final class StubBridge: MyNASBridgeTransport {
        func request(_ command: String, sourceID: String, queryID: String,
                     fields: [String: Any], event: (([String: Any]) -> Void)?) async throws -> [String: Any] {
            switch command {
            case "discover": return ["event": "capabilities"]
            case "login": return ["event": "authState", "state": "scopeReady", "isManager": false,
                                  "webFileURL": "http://fn.example.invalid/"]
            case "selectScope": return ["event": "scopeState", "state": "scopeReady", "scopes": ["/vol1/1000"]]
            default: return [:]
            }
        }
    }

    private func provider(host: String = "fn.example.invalid") async throws -> NASSearchProvider {
        var config = NASSourceConfig(vendor: .fnos, host: host, port: 80,
                                     username: "tester", scopes: ["/vol1/1000"])
        config.usePlainHTTP = true
        let subject = NASSearchProvider(bridge: StubBridge(), config: config, port: 80)
        try await subject.login(account: "tester", password: "")
        _ = try await subject.selectScopes(["/vol1/1000"])
        return subject
    }

    private func payload(sourceID: String, path: String = "/vol1/1000/报告.txt",
                         target: [String: Any]) -> [String: Any] {
        ["id": "1:" + path, "name": (path as NSString).lastPathComponent,
         "path": path, "fileType": "document", "size": 3,
         "sourceID": sourceID, "canOpen": true, "openTarget": target]
    }

    func testDeviceMappedShareIsAcceptedWithoutScopeMembership() async throws {
        let p = try await provider()
        let row = try XCTUnwrap(p.result(payload(
            sourceID: p.source.id,
            target: ["kind": "smbLocation", "host": "fn.example.invalid",
                     "share": "备份", "relativeSegments": ["子", "x.pdf"]])))
        guard case .smbLocation(let url) = row.openTarget else {
            return XCTFail("设备共享名应放行，实际：\(row.openTarget)")
        }
        XCTAssertEqual(url.path, "/备份/子/x.pdf")
        XCTAssertFalse(row.canOpen, "SMB 行等 Swift 挂载核对")
    }

    func testCrossHostSMBTargetIsRejected() async throws {
        let p = try await provider()
        let row = try XCTUnwrap(p.result(payload(
            sourceID: p.source.id,
            target: ["kind": "smbLocation", "host": "evil.example.invalid",
                     "share": "备份", "relativeSegments": ["x.pdf"]])))
        XCTAssertEqual(row.openTarget, .unavailable, "host 不一致必须拒绝")
    }

    func testFolderLevelWebFallbackIsAccepted() async throws {
        let p = try await provider()
        let row = try XCTUnwrap(p.result(payload(
            sourceID: p.source.id,
            target: ["kind": "webLocation", "url": "http://fn.example.invalid/"])))
        guard case .webURL(let url) = row.openTarget else {
            return XCTFail("站点首页兜底应放行，实际：\(row.openTarget)")
        }
        XCTAssertEqual(url.path, "/")
        XCTAssertTrue(row.canOpen, "网页行点开就能到")
    }

    func testWebFallbackStillRejectsCrossOriginAndSmuggledParts() async throws {
        let p = try await provider()
        let crossHost = try XCTUnwrap(p.result(payload(
            sourceID: p.source.id,
            target: ["kind": "webLocation", "url": "http://evil.example.invalid/"])))
        XCTAssertEqual(crossHost.openTarget, .unavailable, "换主机的网页兜底必须拒绝")
        let withQuery = try XCTUnwrap(p.result(payload(
            sourceID: p.source.id,
            target: ["kind": "webLocation", "url": "http://fn.example.invalid/?token=abc"])))
        XCTAssertEqual(withQuery.openTarget, .unavailable, "查询串必须拒绝")
    }
}
