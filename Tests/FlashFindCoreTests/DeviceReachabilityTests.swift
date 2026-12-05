import XCTest
import Foundation
@testable import FlashFindCore

final class DeviceReachabilityTests: XCTestCase {

    func testATCPConnectAloneIsNotEvidenceOfAnOnlineDevice() {
        XCTAssertEqual(DeviceReachability.evidence(statusCode: nil, transportErrorCode: nil), .unknown)
        XCTAssertEqual(DeviceReachability.display(ready: true, evidence: .unknown), .connected)
    }

    func testARealHTTPResponseIsTheEvidenceWeNeed() {
        XCTAssertEqual(DeviceReachability.evidence(statusCode: 200, transportErrorCode: nil), .responded)
        XCTAssertEqual(DeviceReachability.evidence(statusCode: 401, transportErrorCode: nil), .responded)
        XCTAssertEqual(DeviceReachability.evidence(statusCode: 404, transportErrorCode: nil), .responded)
        XCTAssertEqual(DeviceReachability.display(ready: true, evidence: .responded), .connected)
    }

    func testAProxyErrorPageIsNeitherOnlineNorOffline() {
        for code in [500, 502, 503, 504] {
            XCTAssertEqual(DeviceReachability.evidence(statusCode: code, transportErrorCode: nil), .unknown,
                           "\(code) 不该被当成在线")
        }
        XCTAssertEqual(DeviceReachability.display(ready: true, evidence: .unknown), .connected)
    }

    func testTimeoutAndTLSFailureAreTheRealOfflineEvidence() {
        for code in [-1001, -1004, -1200, -1202] {
            XCTAssertEqual(DeviceReachability.evidence(statusCode: nil, transportErrorCode: code), .unreachable)
        }
        XCTAssertEqual(DeviceReachability.display(ready: true, evidence: .unreachable), .deviceOffline)
    }

    func testLocalNetworkLossIsNotEvidenceAgainstTheDevice() {
        for code in [-1009, -1005, -999] {
            XCTAssertEqual(DeviceReachability.evidence(statusCode: nil, transportErrorCode: code), .unknown)
        }
    }

    func testAnUnreadySourceNeverShowsConnectedRegardlessOfEvidence() {
        for evidence in [DeviceReachability.Evidence.responded, .unreachable, .unknown] {
            XCTAssertEqual(DeviceReachability.display(ready: false, evidence: evidence), .notConnected)
        }
    }

    func testOfflineDisplayDoesNotConsumeTheReadyState() {
        let ready = true
        XCTAssertEqual(DeviceReachability.display(ready: ready, evidence: .unreachable), .deviceOffline)
        XCTAssertEqual(DeviceReachability.display(ready: ready, evidence: .responded), .connected,
                       "设备恢复拿到响应后必须自动回到已连接，不需要重新登录")
        XCTAssertTrue(ready)
    }

    func testProbeOnlyRunsForReadyEnabledConfiguredSources() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertTrue(DeviceReachability.shouldProbe(ready: true, enabled: true,
                                                     isConnectConfigured: true,
                                                     lastProbeAt: nil, now: now))
        XCTAssertFalse(DeviceReachability.shouldProbe(ready: false, enabled: true,
                                                      isConnectConfigured: true,
                                                      lastProbeAt: nil, now: now))
        XCTAssertFalse(DeviceReachability.shouldProbe(ready: true, enabled: false,
                                                      isConnectConfigured: true,
                                                      lastProbeAt: nil, now: now))
        XCTAssertFalse(DeviceReachability.shouldProbe(ready: true, enabled: true,
                                                      isConnectConfigured: false,
                                                      lastProbeAt: nil, now: now))
    }

    func testCooldownPreventsRepeatedNetworkHits() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let recent = now.addingTimeInterval(-5)
        XCTAssertFalse(DeviceReachability.shouldProbe(ready: true, enabled: true,
                                                      isConnectConfigured: true,
                                                      lastProbeAt: recent, now: now))
        let old = now.addingTimeInterval(-DeviceReachability.probeCooldown - 1)
        XCTAssertTrue(DeviceReachability.shouldProbe(ready: true, enabled: true,
                                                     isConnectConfigured: true,
                                                     lastProbeAt: old, now: now))
    }

    func testSynologyProbeUsesThePublicAPIInfoEndpointWithoutCredentials() {
        let url = DeviceReachability.probeURL(scheme: "https", host: "192.0.2.96", port: 5001,
                                              basePath: "", isSynology: true)
        XCTAssertEqual(url?.host, "192.0.2.96")
        XCTAssertEqual(url?.port, 5001)
        XCTAssertEqual(url?.path, "/webapi/query.cgi")
        let query = url?.query ?? ""
        XCTAssertTrue(query.contains("api=SYNO.API.Info"))
        XCTAssertTrue(query.contains("method=query"))
        XCTAssertFalse(query.contains("query=报告"))
        XCTAssertFalse(query.contains("account"))
        XCTAssertFalse(query.contains("passwd"))
    }

    func testOtherVendorsProbeTheConfiguredRoot() {
        let url = DeviceReachability.probeURL(scheme: "http", host: "192.0.2.88", port: 5244,
                                              basePath: "/dav", isSynology: false)
        XCTAssertEqual(url?.absoluteString, "http://192.0.2.88:5244/dav")
        let root = DeviceReachability.probeURL(scheme: "http", host: "192.0.2.88", port: 5244,
                                               basePath: "", isSynology: false)
        XCTAssertEqual(root?.path, "/")
    }

    func testProbeURLRejectsAnIncompleteConfiguration() {
        XCTAssertNil(DeviceReachability.probeURL(scheme: "https", host: "", port: 5001,
                                                 basePath: "", isSynology: true))
        XCTAssertNil(DeviceReachability.probeURL(scheme: "https", host: "192.0.2.96", port: 0,
                                                 basePath: "", isSynology: true))
    }

    func testOfflineWordingHasASingleSource() {
        XCTAssertEqual(DeviceReachability.offlineDetail, "设备不可达")
        XCTAssertEqual(DeviceReachability.offlineDiagnostic, "设备不可达")
    }
}
