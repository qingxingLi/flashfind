import XCTest
@testable import FlashFindCore

final class DiscoveredDeviceDraftTests: XCTestCase {

    func testSwitchingVendorAppliesDeviceAddressAndClearsOldUsername() {
        let draft = NASSourceConfig(name: "旧名字", vendor: .qnap,
                                    host: "10.0.0.9", port: 445, username: "olduser")
        let device = DiscoveredDevice(name: "公司 NAS", host: "192.168.1.96", port: 5001,
                                      serviceType: "_synology-dsm._tcp")
        let result = DiscoveredDeviceDraft.apply(device, to: draft)
        XCTAssertEqual(result.vendor, .synology)
        XCTAssertEqual(result.host, "192.168.1.96")
        XCTAssertEqual(result.port, 5001)
        XCTAssertEqual(result.username, "", "换品牌要清掉旧账号，否则新品牌带着旧账号去登录")
        XCTAssertEqual(result.name, "旧名字", "已有名字不被设备名覆盖")
    }

    func testSameVendorKeepsUsernameWhileUpdatingAddress() {
        let draft = NASSourceConfig(name: "已有名", vendor: .synology,
                                    host: "10.0.0.9", port: 5000, username: "keepme")
        let device = DiscoveredDevice(name: "公司 NAS", host: "192.168.1.96", port: 5001,
                                      serviceType: "_synology-dsm._tcp")
        let result = DiscoveredDeviceDraft.apply(device, to: draft)
        XCTAssertEqual(result.vendor, .synology)
        XCTAssertEqual(result.host, "192.168.1.96")
        XCTAssertEqual(result.port, 5001)
        XCTAssertEqual(result.username, "keepme")
        XCTAssertEqual(result.name, "已有名")
    }

    func testExistingNameIsNotOverwrittenByDeviceName() {
        let draft = NASSourceConfig(name: "我起的名字", vendor: .synology)
        let device = DiscoveredDevice(name: "公司 NAS", host: "192.168.1.96", port: 5001,
                                      serviceType: "_synology-dsm._tcp")
        XCTAssertEqual(DiscoveredDeviceDraft.apply(device, to: draft).name, "我起的名字")
    }

    func testEmptyNameIsFilledWithDeviceName() {
        let draft = NASSourceConfig(name: "", vendor: .synology)
        let device = DiscoveredDevice(name: "公司 NAS", host: "192.168.1.96", port: 5001,
                                      serviceType: "_synology-dsm._tcp")
        XCTAssertEqual(DiscoveredDeviceDraft.apply(device, to: draft).name, "公司 NAS")
    }

    func testEmptyDeviceNameLeavesNameEmpty() {
        let draft = NASSourceConfig(name: "", vendor: .synology)
        let device = DiscoveredDevice(name: "", host: "192.168.1.96", port: 5001,
                                      serviceType: "_synology-dsm._tcp")
        XCTAssertEqual(DiscoveredDeviceDraft.apply(device, to: draft).name, "")
    }
}
