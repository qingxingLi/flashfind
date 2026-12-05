import XCTest
@testable import FlashFindCore

final class SearchRequestPlanTests: XCTestCase {

    private let local = "local"
    private let apps = "local_apps"
    private let nasA = "nas-A"
    private let nasB = "nas-B"

    private func plan(includeLocal: Bool,
                      includeNAS: Bool,
                      includeApps: Bool = false,
                      candidates: [(String, Bool, Bool)]) -> Set<String> {
        SearchRequestPlan(
            localSourceID: local,
            appSourceID: apps,
            includeLocal: includeLocal,
            includeApps: includeApps,
            includeNAS: includeNAS,
            nasCandidates: candidates.map { (sourceID: $0.0, ready: $0.1, enabled: $0.2) }
        ).sourceIDs
    }

    func testAllScopeRequestsLocalAndNAS() {
        let ids = plan(includeLocal: true, includeNAS: true,
                       candidates: [(nasA, true, true), (nasB, true, true)])
        XCTAssertEqual(ids, [local, nasA, nasB])
    }

    func testMasterSwitchOffSkipsAllNAS() {
        let ids = plan(includeLocal: true, includeNAS: false,
                       candidates: [(nasA, true, true), (nasB, true, true)])
        XCTAssertEqual(ids, [local])
    }

    func testNASScopeSkipsLocal() {
        let ids = plan(includeLocal: false, includeNAS: true,
                       candidates: [(nasA, true, true)])
        XCTAssertEqual(ids, [nasA])
    }

    func testPerSourceDisableAffectsOnlyThatSource() {
        let ids = plan(includeLocal: false, includeNAS: true,
                       candidates: [(nasA, true, false), (nasB, true, true)])
        XCTAssertEqual(ids, [nasB])
    }

    func testNotReadySourceIsNotRequested() {
        let ids = plan(includeLocal: false, includeNAS: true,
                       candidates: [(nasA, false, true)])
        XCTAssertTrue(ids.isEmpty)
    }

    func testFreshInstallEndToEndRequestsNAS() {
        let enabled = NASMasterSwitch.resolve(stored: nil, legacy: nil)
        let ids = plan(includeLocal: true, includeNAS: enabled,
                       candidates: [(nasA, true, true)])
        XCTAssertTrue(ids.contains(nasA), "全新安装 + 已连接 ⇒ NAS 必须被请求")
        XCTAssertTrue(ids.contains(local))
    }

    func testEmptyPlan() {
        let plan = SearchRequestPlan(localSourceID: local, appSourceID: apps,
                                     includeLocal: false, includeApps: false,
                                     includeNAS: true, nasCandidates: [])
        XCTAssertTrue(plan.isEmpty)
        XCTAssertTrue(plan.sourceIDs.isEmpty)
    }

    func testAppsAreRequestedAlongsideLocal() {
        let ids = plan(includeLocal: true, includeNAS: true, includeApps: true,
                       candidates: [(nasA, true, true)])
        XCTAssertEqual(ids, [local, apps, nasA])
    }

    func testAppsAreSkippedWhenNotRequested() {
        let ids = plan(includeLocal: true, includeNAS: true, includeApps: false,
                       candidates: [(nasA, true, true)])
        XCTAssertFalse(ids.contains(apps))
    }

    func testNASScopeSkipsApps() {
        let ids = plan(includeLocal: false, includeNAS: true, includeApps: false,
                       candidates: [(nasA, true, true)])
        XCTAssertFalse(ids.contains(apps))
        XCTAssertFalse(ids.contains(local))
    }
}
