import XCTest
@testable import FlashFindCore

final class SSDPDescriptionParserTests: XCTestCase {

    private let ds124XML = """
    <?xml version="1.0"?>
    <root xmlns="urn:schemas-upnp-org:device-1-0">
        <specVersion>
            <major>1</major>
            <minor>0</minor>
        </specVersion>
        <device>
            <deviceType>urn:schemas-upnp-org:device:Basic:1</deviceType>
            <friendlyName>demo-synology (DS124)</friendlyName>
            <manufacturer>Synology</manufacturer>
            <manufacturerURL>https://www.synology.com</manufacturerURL>
            <modelDescription>Synology NAS</modelDescription>
            <modelName>DS124</modelName>
            <modelNumber>DS124 7.2-72806</modelNumber>
            <modelType>NAS</modelType>
            <serialNumber>02005e000096</serialNumber>
            <UDN>uuid:73796E6F-6473-6D00-0000-02005e000096</UDN>
            <serviceList>
                <service>
                    <URLBase>http://192.168.1.96:5000</URLBase>
                    <serviceType>urn:schemas-dummy-com:service:Dummy:1</serviceType>
                </service>
            </serviceList>
            <presentationURL>http://192.168.1.96:5000/</presentationURL>
        </device>
    </root>
    """

    private let tvXML = """
    <?xml version="1.0"?>
    <root xmlns="urn:schemas-upnp-org:device-1-0">
    <device>
    <deviceType>urn:schemas-upnp-org:device:MediaRenderer:1</deviceType>
    <friendlyName>FF 75S365C-5475(192.168.1.58)</friendlyName>
    <manufacturer>TCL</manufacturer>
    <modelDescription>Media Renderer</modelDescription>
    <modelName>Windows Media Player</modelName>
    <UDN>uuid:cccc0000-1111-4222-8333-000000000003</UDN>
    </device>
    <URLBase>http://192.168.1.58:49152</URLBase>
    </root>
    """


    func testParsesRealDS124Description() {
        let identity = SSDPDescriptionParser.parse(ds124XML)
        XCTAssertEqual(identity.manufacturer, "Synology")
        XCTAssertEqual(identity.modelName, "DS124")
        XCTAssertEqual(identity.modelDescription, "Synology NAS")
        XCTAssertEqual(identity.friendlyName, "demo-synology (DS124)")
        XCTAssertEqual(identity.serialNumber, "02005e000096",
                       "serialNumber 是去冒号 MAC，归并时就靠它跟 ARP 的 MAC 对上")
        XCTAssertEqual(identity.deviceType, "urn:schemas-upnp-org:device:Basic:1")
    }

    func testParsedIdentityIsClassifiedAsNAS() {
        let identity = SSDPDescriptionParser.parse(ds124XML)
        var evidence = DeviceEvidence(host: "192.168.1.96", sources: [.ssdp])
        evidence.ssdp = identity
        XCTAssertEqual(DeviceClassifier.classify(evidence).kind, .nas)
    }

    func testTVIsNotMistakenForNAS() {
        let identity = SSDPDescriptionParser.parse(tvXML)
        XCTAssertEqual(identity.manufacturer, "TCL")
        var evidence = DeviceEvidence(host: "192.168.1.58", sources: [.ssdp])
        evidence.ssdp = identity
        XCTAssertEqual(DeviceClassifier.classify(evidence).kind, .appliance)
    }

    func testGarbageInputStaysEmpty() {
        let identity = SSDPDescriptionParser.parse("")
        XCTAssertNil(identity.manufacturer)
        XCTAssertNil(identity.modelName)
        XCTAssertNil(identity.serialNumber)
        XCTAssertEqual(SSDPDescriptionParser.parse("not xml at all").manufacturer, nil)
    }

    func testEmptyTagBecomesNil() {
        let identity = SSDPDescriptionParser.parse("<device><manufacturer></manufacturer></device>")
        XCTAssertNil(identity.manufacturer)
    }


    func testServerHeaderAloneIdentifiesSynology() {
        XCTAssertEqual(SSDPDescriptionParser.vendorHint(fromServerHeader: "Synology/DSM/192.168.3.4"),
                       .synology)
        var identity = SSDPIdentity()
        identity.server = "Synology/DSM/192.168.3.4"
        var evidence = DeviceEvidence(host: "192.168.1.88", sources: [.ssdp])
        evidence.ssdp = identity
        XCTAssertEqual(DeviceClassifier.classify(evidence).kind, .nas,
                       "description.xml 拉不到，只剩 SERVER 头也要认出群晖")
    }

    func testServerHeaderWithoutVendorYieldsNil() {
        XCTAssertNil(SSDPDescriptionParser.vendorHint(fromServerHeader: "vxWorks/5.5 UPnP/1.0 FAC1900R/1.1"))
        XCTAssertNil(SSDPDescriptionParser.vendorHint(fromServerHeader: nil))
        XCTAssertNil(SSDPDescriptionParser.vendorHint(fromServerHeader: ""))
    }


    func testMakeDevicesCarriesNamePortAndKind() {
        var synology = DeviceEvidence(host: "192.168.1.88", sources: [.synologyDiscovery])
        synology.synology = SynologyResponse(serverName: "FAKENAS001", dsmHTTPPort: 5002,
                                             dsmHTTPSPort: 5003, model: "DS1621+")
        let merged = DeviceMerger.merge([synology])
        let devices = NetworkDiscovery.makeDevices(from: merged, existing: [])
        XCTAssertEqual(devices.count, 1)
        XCTAssertEqual(devices[0].name, "FAKENAS001")
        XCTAssertEqual(devices[0].host, "192.168.1.88")
        XCTAssertEqual(devices[0].port, 5003, "DSM HTTPS 优于 HTTP")
        XCTAssertEqual(devices[0].kind, .nas)
        XCTAssertEqual(devices[0].model, "DS1621+")
    }

    func testAddressTextOmitsPortWhenThereIsNoPortEvidence() {
        let arpOnly = DeviceEvidence(host: "192.168.1.7", sources: [.arp])
        let devices = NetworkDiscovery.makeDevices(from: DeviceMerger.merge([arpOnly]), existing: [])
        XCTAssertEqual(devices[0].port, 0)
        XCTAssertEqual(devices[0].addressText, "192.168.1.7")
        XCTAssertEqual(devices[0].kind, .unknown, "只有 ARP 证据不给默认显示资格")
    }

    func testMakeDevicesMarksAndSortsAlreadyAddedLast() {
        let existing = NASSourceConfig(name: "已添加", vendor: .synology,
                                       host: "192.168.1.96", port: 5001, username: "u")
        func host(_ ip: String) -> DeviceEvidence {
            var item = DeviceEvidence(host: ip, sources: [.synologyDiscovery])
            item.synology = SynologyResponse(serverName: ip, dsmHTTPSPort: 5001)
            return item
        }
        let devices = NetworkDiscovery.makeDevices(
            from: DeviceMerger.merge([host("192.168.1.96"), host("192.168.1.88")]),
            existing: [existing])
        XCTAssertEqual(devices.map(\.host), ["192.168.1.88", "192.168.1.96"], "没添加的排前面")
        XCTAssertTrue(devices[1].alreadyAdded)
        XCTAssertFalse(devices[0].alreadyAdded)
    }

    func testMakeDevicesSortsNASFirst() {
        var nas = DeviceEvidence(host: "192.168.1.2", sources: [.synologyDiscovery])
        nas.synology = SynologyResponse(serverName: "nas", model: "DS124")
        var fileServer = DeviceEvidence(host: "192.168.1.1", sources: [.bonjour])
        fileServer.serviceTypes = ["_smb._tcp"]
        let unknown = DeviceEvidence(host: "192.168.1.3", sources: [.arp])
        let devices = NetworkDiscovery.makeDevices(
            from: DeviceMerger.merge([unknown, fileServer, nas]), existing: [])
        XCTAssertEqual(devices.map(\.kind), [.nas, .fileServer, .unknown])
    }
}
