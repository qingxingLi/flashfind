import XCTest
@testable import FlashFindCore

final class SearchProviderListTests: XCTestCase {

    func testLocalFirstAppsSecondNASSorted() {
        let ordered = SearchProviderList.orderedSourceIDs(
            localSourceID: "local_mac", appSourceID: "local_apps",
            nasSourceIDs: ["nas-b", "nas-a"])
        XCTAssertEqual(ordered, ["local_mac", "local_apps", "nas-a", "nas-b"])
    }

    func testAppsArePresentExactlyOnce() {
        let ordered = SearchProviderList.orderedSourceIDs(
            localSourceID: "local_mac", appSourceID: "local_apps",
            nasSourceIDs: ["nas-a"])
        XCTAssertEqual(ordered.filter { $0 == "local_apps" }.count, 1,
                       "应用搜索不在列表里，用户搜 app 永远没结果")
        XCTAssertEqual(ordered[1], "local_apps", "应用搜索跟在本机后面，不许被 NAS 挤到前面")
    }

    func testNoNASLeavesLocalAndApps() {
        XCTAssertEqual(SearchProviderList.orderedSourceIDs(
            localSourceID: "local_mac", appSourceID: "local_apps", nasSourceIDs: []),
                       ["local_mac", "local_apps"])
    }
}
