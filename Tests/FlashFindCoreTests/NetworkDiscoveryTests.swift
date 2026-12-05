import XCTest
@testable import FlashFindCore

final class NetworkDiscoveryTests: XCTestCase {

    func testOnlyPrivateIPv4IsScannable() {
        for address in ["10.0.0.1", "10.255.255.254", "172.16.0.1", "172.31.255.254",
                        "192.168.1.1", "192.168.255.254"] {
            XCTAssertTrue(NetworkDiscovery.isPrivateIPv4(address), "\(address) 是私有地址")
        }
        for address in ["8.8.8.8", "1.1.1.1", "172.15.0.1", "172.32.0.1",
                        "192.169.0.1", "11.0.0.1", "127.0.0.1", ""] {
            XCTAssertFalse(NetworkDiscovery.isPrivateIPv4(address), "\(address) 不该被当成可扫网段")
        }

        XCTAssertFalse(NetworkDiscovery.isPrivateIPv4("192.168.1"))
        XCTAssertFalse(NetworkDiscovery.isPrivateIPv4("192.168.4.256"))
        XCTAssertFalse(NetworkDiscovery.isPrivateIPv4("nas.local"))
    }

    func testSubnetHostsForSlash24ExcludesSelfAndEdges() {
        let hosts = NetworkDiscovery.subnetHosts(localAddress: "192.168.1.5", netmask: "255.255.255.0")
        XCTAssertEqual(hosts.count, 253,
                       "256 个地址去掉网络号、广播地址，再排掉本机自己，剩 253")
        XCTAssertEqual(hosts.first, "192.168.1.1")
        XCTAssertEqual(hosts.last, "192.168.1.254")
        XCTAssertFalse(hosts.contains("192.168.1.5"), "不该去连自己")
        XCTAssertFalse(hosts.contains("192.168.1.0"), "网络号不是主机")
        XCTAssertFalse(hosts.contains("192.168.1.255"), "广播地址不是主机")
    }

    func testWideSubnetIsTruncatedToOneSlash24() {
        let hosts = NetworkDiscovery.subnetHosts(localAddress: "192.168.2.7", netmask: "255.255.0.0")
        XCTAssertEqual(hosts.count, 253, "宽掩码必须截断到一个 /24，不能枚举 6 万个地址")
        XCTAssertTrue(hosts.allSatisfy { $0.hasPrefix("192.168.2.") },
                      "截断后应当只扫本机所在的那一段，实际首个是：\(hosts.first ?? "空")")
        XCTAssertFalse(hosts.contains("192.168.2.7"))
    }

    func testNarrowSubnetUsesItsRealRange() {
        let hosts = NetworkDiscovery.subnetHosts(localAddress: "10.0.0.7", netmask: "255.255.255.128")
        XCTAssertEqual(hosts.count, 125,
                       "/25 有 126 个可用主机地址，排掉本机自己剩 125")
        XCTAssertEqual(hosts.first, "10.0.0.1")
        XCTAssertEqual(hosts.last, "10.0.0.126")
    }

    func testSubnetHostsReturnsEmptyWhenNotScannable() {
        XCTAssertTrue(NetworkDiscovery.subnetHosts(localAddress: "8.8.8.8", netmask: "255.255.255.0").isEmpty,
                      "公网地址不该产生扫描目标")
        XCTAssertTrue(NetworkDiscovery.subnetHosts(localAddress: "192.168.4.5", netmask: "").isEmpty)
        XCTAssertTrue(NetworkDiscovery.subnetHosts(localAddress: "", netmask: "255.255.255.0").isEmpty)
        XCTAssertTrue(NetworkDiscovery.subnetHosts(localAddress: "192.168.4.5", netmask: "0.0.0.0").isEmpty)
    }

    func testBrowseListExcludesTrueNoise() {
        for noisy in ["_http._tcp", "_https._tcp", "_raop._tcp", "_companion-link._tcp", "_(audio?)._tcp"] {
            XCTAssertFalse(NetworkDiscovery.browsedServiceTypes.contains(noisy),
                           "\(noisy) 会把无关设备全捞出来，不该浏览")
        }
    }

    func testTypeOnlyServicesNeverBecomeCandidates() {
        let typeOnly = NetworkDiscovery.browsedTypeOnlyServiceTypes
        XCTAssertTrue(typeOnly.isSubset(of: Set(NetworkDiscovery.browsedServiceTypes)),
                      "只用于判类型的服务也必须被浏览，否则拿不到它的信息")
        for type in typeOnly {
            XCTAssertTrue(["_device-info._tcp", "_airplay._tcp", "_ipp._tcp",
                           "_diskstation._tcp", "_qnap._tcp"].contains(type),
                          "\(type) 不在已知的「只判类型」清单里，要连得上才该浏览")
        }
    }

    func testBrowseListCoversWebDAVs() {
        XCTAssertTrue(NetworkDiscovery.browsedServiceTypes.contains("_webdavs._tcp"),
                      "群晖广播的是 _webdavs（HTTPS WebDAV），不是 _webdav")
    }

    func testShownByDefaultKeepsOnlyNASAndFileServers() {
        let nas = DiscoveredDevice(name: "a", host: "192.168.4.2", port: 5001, kind: .nas)
        let fileServer = DiscoveredDevice(name: "b", host: "192.168.4.6", port: 445, kind: .fileServer)
        let computer = DiscoveredDevice(name: "c", host: "192.168.4.3", port: 445, kind: .computer)
        let appliance = DiscoveredDevice(name: "d", host: "192.168.4.4", port: 631, kind: .appliance)
        let unknown = DiscoveredDevice(name: "e", host: "192.168.4.5", port: 445, kind: .unknown)

        let shown = NetworkDiscovery.shownByDefault([nas, fileServer, computer, appliance, unknown])
        XCTAssertEqual(Set(shown.map(\.host)), ["192.168.4.2", "192.168.4.6"])
    }

    func testCandidateServiceTypesAreConnectable() {
        let candidates = Set(NetworkDiscovery.browsedServiceTypes)
            .subtracting(NetworkDiscovery.browsedTypeOnlyServiceTypes)
        XCTAssertTrue(candidates.isSubset(of: ["_smb._tcp", "_webdav._tcp", "_webdavs._tcp",
                                               "_afpovertcp._tcp", "_synology-dsm._tcp"]))
        XCTAssertTrue(candidates.contains("_smb._tcp"), "SMB 是命中率最高的一类，不能丢")
        XCTAssertTrue(candidates.contains("_synology-dsm._tcp"), "群晖私有服务能直接认出群晖，不能丢")
    }

    func testVendorHintOnlyClaimsWhatItKnows() {
        XCTAssertEqual(NetworkDiscovery.vendorHint(forServiceType: "_synology-dsm._tcp"), .synology)
        XCTAssertEqual(NetworkDiscovery.vendorHint(forServiceType: "_synology-dsm._tcp."), .synology,
                       "NetService 传来的类型带尾点也要能认")
        XCTAssertNil(NetworkDiscovery.vendorHint(forServiceType: "_smb._tcp"),
                     "SMB 任何品牌都可能提供，不能据此断言品牌")
        XCTAssertNil(NetworkDiscovery.vendorHint(forServiceType: "_webdav._tcp"))
        XCTAssertNil(NetworkDiscovery.vendorHint(forServiceType: ""))
    }

    func testDeviceIdentityIgnoresDisplayName() {
        func device(_ name: String, _ port: Int) -> DiscoveredDevice {
            DiscoveredDevice(name: name, host: "192.168.1.96", port: port,
                             serviceType: "_smb._tcp", origin: .bonjour)
        }
        XCTAssertEqual(device("甲", 5001).id, device("乙", 5001).id)
        XCTAssertNotEqual(device("甲", 5001).id, device("甲", 5000).id)
    }

    func testProbePortsPutDSMFirst() {
        XCTAssertEqual(NetworkDiscovery.probePorts, [5001, 5003, 5000, 5002, 5005, 445])
        XCTAssertGreaterThan(NetworkDiscovery.probeConcurrency, 0)

        XCTAssertLessThanOrEqual(NetworkDiscovery.probeConcurrency, 32)
        XCTAssertGreaterThan(NetworkDiscovery.probeTimeout, 0)
    }

    func testProbePortsCoverWebDAVForSilentDevices() {
        XCTAssertTrue(NetworkDiscovery.probePorts.contains(5005),
                      "5005 是群晖/飞牛 WebDAV 的明文端口，不广播的设备只能靠它命中")
        XCTAssertTrue(NetworkDiscovery.probePorts.contains(445),
                      "SMB 445 是通用兜底，不能丢")

        guard let idx5005 = NetworkDiscovery.probePorts.firstIndex(of: 5005),
              let idx445 = NetworkDiscovery.probePorts.firstIndex(of: 445) else {
            return XCTFail("5005 与 445 必须都在探测端口里")
        }
        XCTAssertLessThan(idx5005, idx445, "5005 要排在 445 前面，否则命中 SMB 端口")
    }

    func testFullSubnetScanStaysWithinBudget() {
        let worst = 253.0 * 4.0 * NetworkDiscovery.probeTimeout
            / Double(NetworkDiscovery.probeConcurrency)
        XCTAssertLessThanOrEqual(worst, 60.0,
                                 "整轮扫描最坏 \(worst)s 超过 60s：加端口就要同步压超时")
    }

    func testDiscoveryBrowsesDeviceInfoService() {
        XCTAssertTrue(NetworkDiscovery.browsedServiceTypes.contains("_device-info._tcp"),
                      "不拿 _device-info 就没有型号，判别不了电脑和 NAS")
    }
}
