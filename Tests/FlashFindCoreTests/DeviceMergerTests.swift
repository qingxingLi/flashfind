import XCTest
@testable import FlashFindCore

final class DeviceMergerTests: XCTestCase {


    func testMultiNICSynologyIsMergedIntoOneDevice() {
        let synology = SynologyResponse(serverName: "FAKENAS001",
                                        ip: "192.168.1.88",
                                        mac: "02:00:5E:00:00:88",
                                        dsmHTTPPort: 5002,
                                        dsmHTTPSPort: 5003,
                                        dsmVersion: "7.3.2",
                                        model: "DS1621+",
                                        serial: "FAKE000000001")
        var primary = DeviceEvidence(host: "192.168.1.88", sources: [.synologyDiscovery, .arp])
        primary.mac = "02:00:5E:00:00:88"
        primary.synology = synology
        primary.openPorts = [445]

        let second = DeviceEvidence(host: "192.168.1.152",
                                    sources: [.ssdp, .arp],
                                    ssdp: SSDPIdentity(location: "http://192.168.1.152:5000/description.xml",
                                                       manufacturer: "Synology",
                                                       modelName: "DS1621+",
                                                       serialNumber: "FAKE000000001"),
                                    additionalHosts: ["192.168.3.4"])
        let third = DeviceEvidence(host: "192.168.3.4", sources: [.arp])

        let merged = DeviceMerger.merge([primary, second, third])

        XCTAssertEqual(merged.count, 1, "三块网卡是同一台设备")
        XCTAssertEqual(merged[0].host, "192.168.1.88", "主 IP 取最小的那个，输出才稳定")
        XCTAssertEqual(merged[0].additionalHosts, ["192.168.1.152", "192.168.3.4"])
        XCTAssertEqual(merged[0].model, "DS1621+")
        XCTAssertEqual(merged[0].displayName, "FAKENAS001", "显示名优先用设备自报的服务器名")
        XCTAssertEqual(merged[0].bestPort, 5003, "DSM HTTPS 优先于 SMB 445")
        XCTAssertEqual(merged[0].evidence.sources,
                       Set<DiscoverySource>([.synologyDiscovery, .ssdp, .arp]),
                       "三路来源都要并进来")
    }

    func testMACNormalizationMatchesAcrossFormats() {
        let a = DeviceEvidence(host: "192.168.1.10", mac: "02:00:5E:00:00:88", sources: [.arp])
        let b = DeviceEvidence(host: "192.168.1.11",
                               sources: [.ssdp],
                               ssdp: SSDPIdentity(serialNumber: "02005e000088"))
        let merged = DeviceMerger.merge([a, b])
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged[0].additionalHosts, ["192.168.1.11"])
    }

    func testAdditionalHostIPAlsoMerges() {
        let a = DeviceEvidence(host: "192.168.1.88",
                               sources: [.ssdp],
                               ssdp: SSDPIdentity(location: "http://192.168.3.4:5000/desc.xml"),
                               additionalHosts: ["192.168.3.4"])
        let b = DeviceEvidence(host: "192.168.3.4", sources: [.arp])
        let merged = DeviceMerger.merge([a, b])
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged[0].host, "192.168.1.88")
        XCTAssertEqual(merged[0].additionalHosts, ["192.168.3.4"])
    }

    func testTransitiveMergeThroughSharedKeys() {
        let a = DeviceEvidence(host: "192.168.1.1", serials: ["S1"], sources: [.synologyDiscovery])
        let b = DeviceEvidence(host: "192.168.1.2", serials: ["S1", "S2"], sources: [.synologyDiscovery])
        let c = DeviceEvidence(host: "192.168.1.3", serials: ["S2"], sources: [.synologyDiscovery])
        let merged = DeviceMerger.merge([a, b, c])
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged[0].host, "192.168.1.1")
        XCTAssertEqual(merged[0].additionalHosts, ["192.168.1.2", "192.168.1.3"])
    }


    func testDifferentDevicesStaySeparate() {
        let nas = DeviceEvidence(host: "192.168.1.96", mac: "02:00:5E:00:00:96",
                                 serials: ["FAKE000000002"], sources: [.synologyDiscovery])
        let macBook = DeviceEvidence(host: "192.168.1.92", mac: "02:00:5E:00:00:11",
                                     serviceTypes: ["_smb._tcp"], sources: [.bonjour])
        let merged = DeviceMerger.merge([nas, macBook])
        XCTAssertEqual(merged.count, 2)
    }

    func testSameHostEvidenceFoldsIntoOne() {
        var synology = DeviceEvidence(host: "192.168.1.96", sources: [.synologyDiscovery])
        synology.synology = SynologyResponse(serverName: "demo-synology",
                                             mac: "02:00:5E:00:00:96",
                                             model: "DS124",
                                             serial: "FAKE000000002")
        var ssdp = DeviceEvidence(host: "192.168.1.96", sources: [.ssdp])
        ssdp.ssdp = SSDPIdentity(manufacturer: "Synology", modelName: "DS124")
        let arp = DeviceEvidence(host: "192.168.1.96", mac: "02:00:5E:00:00:96", sources: [.arp])
        var bonjour = DeviceEvidence(host: "192.168.1.96", sources: [.bonjour])
        bonjour.serviceTypes = ["_smb._tcp", "_webdavs._tcp", "_afpovertcp._tcp", "_device-info._tcp"]
        bonjour.hostnames = ["demo-synology.local"]
        bonjour.models = ["Xserve"]
        bonjour.openPorts = [445, 5006, 548]

        let merged = DeviceMerger.merge([synology, ssdp, arp, bonjour])
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged[0].evidence.sources,
                       Set<DiscoverySource>([.synologyDiscovery, .ssdp, .arp, .bonjour]))
        XCTAssertEqual(merged[0].evidence.serviceTypes,
                       Set<String>(["_smb._tcp", "_webdavs._tcp", "_afpovertcp._tcp", "_device-info._tcp"]))
        XCTAssertEqual(merged[0].evidence.openPorts, Set<Int>([445, 5006, 548]))
        XCTAssertEqual(merged[0].model, "DS124", "Synology 自报型号优先于 _device-info 的 Xserve")
        XCTAssertEqual(merged[0].displayName, "demo-synology")
        XCTAssertEqual(merged[0].bestPort, 445, "没有 DSM 自报端口时，445 排在 5006/548 之前")
    }


    func testDisplayNamePreferenceOrder() {
        var withSynology = DeviceEvidence(host: "192.168.1.1", hostnames: ["某台设备.local"])
        withSynology.synology = SynologyResponse(serverName: "FAKENAS001")
        withSynology.ssdp = SSDPIdentity(friendlyName: "友好名")
        XCTAssertEqual(DeviceMerger.displayName(of: withSynology, fallback: "192.168.1.1"),
                       "FAKENAS001")

        var withSSDP = DeviceEvidence(host: "192.168.1.2", hostnames: ["某台设备.local"])
        withSSDP.ssdp = SSDPIdentity(friendlyName: "友好名")
        XCTAssertEqual(DeviceMerger.displayName(of: withSSDP, fallback: "192.168.1.2"),
                       "友好名")

        let bonjourOnly = DeviceEvidence(host: "192.168.1.3", hostnames: ["公司 NAS", "z.local"])
        XCTAssertEqual(DeviceMerger.displayName(of: bonjourOnly, fallback: "192.168.1.3"),
                       "公司 NAS")

        let bare = DeviceEvidence(host: "192.168.1.4")
        XCTAssertEqual(DeviceMerger.displayName(of: bare, fallback: "192.168.1.4"), "192.168.1.4")
    }

    func testBestPortPrefersDSMOverEverythingElse() {
        var evidence = DeviceEvidence(host: "192.168.1.88")
        evidence.openPorts = [445, 5005]
        evidence.synology = SynologyResponse(dsmHTTPPort: 5002, dsmHTTPSPort: 5003)
        XCTAssertEqual(DeviceMerger.bestPort(of: evidence), 5003)

        var httpOnly = DeviceEvidence(host: "192.168.1.99")
        httpOnly.openPorts = [445]
        httpOnly.synology = SynologyResponse(dsmHTTPPort: 5002)
        XCTAssertEqual(DeviceMerger.bestPort(of: httpOnly), 5002)

        var bonjourOnly = DeviceEvidence(host: "192.168.1.96")
        bonjourOnly.openPorts = [5006, 548, 445]
        XCTAssertEqual(DeviceMerger.bestPort(of: bonjourOnly), 445,
                       "445 在端口优先级名单里，5006 不在——名单外的口排最后")
        var webdavOnly = DeviceEvidence(host: "192.168.1.97")
        webdavOnly.openPorts = [5006]
        XCTAssertEqual(DeviceMerger.bestPort(of: webdavOnly), 5006,
                       "只有 WebDAV 口时就用它，总比没有强")
    }

    func testBestPortIsZeroWithoutAnyPortEvidence() {
        let arpOnly = DeviceEvidence(host: "192.168.1.7", sources: [.arp])
        XCTAssertEqual(DeviceMerger.bestPort(of: arpOnly), 0)
    }

    func testMoreCompleteSynologyWinsRegardlessOfOrder() {
        let sparse = SynologyResponse(serverName: "FAKENAS001")
        let rich = SynologyResponse(serverName: "FAKENAS001",
                                    mac: "02:00:5E:00:00:88",
                                    dsmHTTPPort: 5002,
                                    dsmHTTPSPort: 5003,
                                    dsmVersion: "7.3.2",
                                    model: "DS1621+",
                                    serial: "FAKE000000001")
        let forward = DeviceMerger.merge([
            DeviceEvidence(host: "192.168.1.88", sources: [.synologyDiscovery], synology: sparse),
            DeviceEvidence(host: "192.168.1.88", sources: [.synologyDiscovery], synology: rich),
        ])
        let backward = DeviceMerger.merge([
            DeviceEvidence(host: "192.168.1.88", sources: [.synologyDiscovery], synology: rich),
            DeviceEvidence(host: "192.168.1.88", sources: [.synologyDiscovery], synology: sparse),
        ])
        XCTAssertEqual(forward[0].evidence.synology?.model, "DS1621+")
        XCTAssertEqual(forward[0].evidence.synology, backward[0].evidence.synology,
                       "合并结果不许依赖证据到达顺序")
    }


    func testOutputIsSortedByIPNumerically() {
        let devices = ["192.168.1.10", "192.168.1.9", "192.168.1.100", "192.168.1.2"]
            .map { DeviceEvidence(host: $0, sources: [.arp]) }
        XCTAssertEqual(DeviceMerger.merge(devices).map(\.host),
                       ["192.168.1.2", "192.168.1.9", "192.168.1.10", "192.168.1.100"])
    }

    func testMergeIsDeterministicRegardlessOfInputOrder() {
        let a = DeviceEvidence(host: "192.168.1.88", mac: "02:00:5E:00:00:88", sources: [.arp])
        let b = DeviceEvidence(host: "192.168.1.152", mac: "02:00:5E:00:00:88", sources: [.arp])
        let c = DeviceEvidence(host: "192.168.1.96", serials: ["FAKE000000002"], sources: [.arp])
        let forward = DeviceMerger.merge([a, b, c])
        let backward = DeviceMerger.merge([c, b, a])
        XCTAssertEqual(forward, backward)
        XCTAssertEqual(forward.count, 2)
    }

    func testEmptyInputStaysEmpty() {
        XCTAssertTrue(DeviceMerger.merge([]).isEmpty)
    }

    func testEvidenceWithoutHostIsDropped() {
        let merged = DeviceMerger.merge([
            DeviceEvidence(host: "", mac: "02:00:5E:00:00:88", sources: [.arp]),
            DeviceEvidence(host: "192.168.1.88", sources: [.arp]),
        ])
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged[0].host, "192.168.1.88")
    }
}
