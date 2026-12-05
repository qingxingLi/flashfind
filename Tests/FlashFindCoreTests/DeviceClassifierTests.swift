import XCTest
@testable import FlashFindCore

final class DeviceClassifierTests: XCTestCase {


    func testXserveModelIsTreatedAsNAS() {
        XCTAssertEqual(DeviceClassifier.kind(fromModel: "Xserve"), .nas)
        XCTAssertEqual(DeviceClassifier.classify(model: "Xserve", serviceTypes: ["_smb._tcp"]), .nas)
    }

    func testRackMacIsTreatedAsNASNotAsAMac() {
        XCTAssertEqual(DeviceClassifier.kind(fromModel: "RackMac3,1"), .nas)
    }

    func testModelEndingWithServerIsNAS() {
        XCTAssertEqual(DeviceClassifier.kind(fromModel: "MacminiServer"), .nas)
    }


    func testAppleComputerModelsAreComputers() {
        XCTAssertEqual(DeviceClassifier.kind(fromModel: "MacBookAir10,1"), .computer)
        XCTAssertEqual(DeviceClassifier.kind(fromModel: "Macmini9,1"), .computer)
        XCTAssertEqual(DeviceClassifier.kind(fromModel: "MacPro7,1"), .computer)
        XCTAssertEqual(DeviceClassifier.kind(fromModel: "iMac21,1"), .computer)
    }

    func testModelMatchingIsCaseInsensitive() {
        XCTAssertEqual(DeviceClassifier.kind(fromModel: "xserve"), .nas)
        XCTAssertEqual(DeviceClassifier.kind(fromModel: "macbookair10,1"), .computer)
    }

    func testEmptyOrWhitespaceModelYieldsNothing() {
        XCTAssertNil(DeviceClassifier.kind(fromModel: nil))
        XCTAssertNil(DeviceClassifier.kind(fromModel: ""))
        XCTAssertNil(DeviceClassifier.kind(fromModel: "   "))
    }

    func testUnrecognizedModelYieldsNothingSoCallerCanFallBack() {
        XCTAssertNil(DeviceClassifier.kind(fromModel: "DS1621plus"))
        XCTAssertNil(DeviceClassifier.kind(fromModel: "RaspberryPi"))
    }


    func testSynologyServiceWinsEvenWithoutModel() {
        XCTAssertEqual(DeviceClassifier.classify(model: nil, serviceTypes: ["_synology-dsm._tcp"]), .nas)
    }

    func testSMBAloneMakesAFileServerNotANAS() {
        XCTAssertEqual(DeviceClassifier.classify(model: nil, serviceTypes: ["_smb._tcp"]), .fileServer)
    }

    func testSMBWithComputerModelIsAComputer() {
        XCTAssertEqual(
            DeviceClassifier.classify(model: "MacBookAir10,1", serviceTypes: ["_smb._tcp"]),
            .computer)
    }

    func testPrinterServicesAreAppliances() {
        XCTAssertEqual(DeviceClassifier.classify(model: nil, serviceTypes: ["_ipp._tcp"]), .appliance)
        XCTAssertEqual(DeviceClassifier.classify(model: nil, serviceTypes: ["_pdl-datastream._tcp"]), .appliance)
    }

    func testAppleConsumerServicesAreComputers() {
        XCTAssertEqual(DeviceClassifier.classify(model: nil, serviceTypes: ["_airplay._tcp"]), .computer)
        XCTAssertEqual(DeviceClassifier.classify(model: nil, serviceTypes: ["_companion-link._tcp"]), .computer)
    }

    func testServiceTypesAreNormalizedBeforeMatching() {
        XCTAssertEqual(
            DeviceClassifier.classify(model: nil, serviceTypes: ["_SYNOLOGY-DSM._TCP."]),
            .nas)
        XCTAssertEqual(
            DeviceClassifier.classify(model: nil, serviceTypes: ["_AirPlay._tcp."]),
            .computer)
    }

    func testNothingToGoOnIsUnknown() {
        XCTAssertEqual(DeviceClassifier.classify(model: nil, serviceTypes: []), .unknown)
    }


    func testSynologyResponseIsNASWithoutAnyOtherEvidence() {
        var evidence = DeviceEvidence(host: "192.168.1.88", sources: [.synologyDiscovery])
        evidence.synology = SynologyResponse(dsmVersion: "7.3.2", model: "DS1621+")
        let result = DeviceClassifier.classify(evidence)
        XCTAssertEqual(result.kind, .nas)
        XCTAssertTrue(result.reason.contains("DS1621+"), "依据里要说得上型号")
    }

    func testSynologyResponseBeatsEverythingElse() {
        var evidence = DeviceEvidence(host: "192.168.1.88", sources: [.synologyDiscovery, .bonjour])
        evidence.synology = SynologyResponse(model: "DS124")
        evidence.models = ["MacBookAir10,1"]
        evidence.serviceTypes = ["_smb._tcp", "_ipp._tcp"]
        XCTAssertEqual(DeviceClassifier.classify(evidence).kind, .nas)
    }


    func testSSDPManufacturerIsNAS() {
        var evidence = DeviceEvidence(host: "192.168.1.88", sources: [.ssdp])
        evidence.ssdp = SSDPIdentity(manufacturer: "Synology", modelName: "DS1621+",
                                     modelDescription: "Synology NAS")
        let result = DeviceClassifier.classify(evidence)
        XCTAssertEqual(result.kind, .nas)
        XCTAssertTrue(result.reason.contains("Synology"))
    }

    func testSSDPModelDescriptionContainingNASIsNAS() {
        var evidence = DeviceEvidence(host: "192.168.1.10", sources: [.ssdp])
        evidence.ssdp = SSDPIdentity(manufacturer: "某厂商", modelDescription: "Home NAS Storage")
        XCTAssertEqual(DeviceClassifier.classify(evidence).kind, .nas)
    }

    func testSSDPMediaRendererIsAppliance() {
        var evidence = DeviceEvidence(host: "192.168.1.58", sources: [.ssdp])
        evidence.ssdp = SSDPIdentity(modelDescription: "Windows Media Renderer",
                                     deviceType: "urn:schemas-upnp-org:device:MediaRenderer:1")
        XCTAssertEqual(DeviceClassifier.classify(evidence).kind, .appliance)
    }

    func testSSDPInternetGatewayIsAppliance() {
        var evidence = DeviceEvidence(host: "192.168.1.89", sources: [.ssdp])
        evidence.ssdp = SSDPIdentity(modelName: "FAC1900R",
                                     deviceType: "urn:schemas-upnp-org:device:InternetGatewayDevice:1")
        XCTAssertEqual(DeviceClassifier.classify(evidence).kind, .appliance)
    }

    func testSSDPWithoutNASMarkersStaysUnknown() {
        var evidence = DeviceEvidence(host: "192.168.1.50", sources: [.ssdp])
        evidence.ssdp = SSDPIdentity(server: "SomeOS/1.0 UPnP/1.1", modelDescription: "Digital Camera")
        XCTAssertEqual(DeviceClassifier.classify(evidence).kind, .unknown)
    }


    func testDiskStationAndQNAPServicesAreNAS() {
        for type in ["_diskstation._tcp", "_qnap._tcp"] {
            var evidence = DeviceEvidence(host: "192.168.1.10", sources: [.bonjour])
            evidence.serviceTypes = [type]
            XCTAssertEqual(DeviceClassifier.classify(evidence).kind, .nas, "\(type) 应当直接认出 NAS")
        }
    }

    func testWebDAVsServiceIsFileServer() {
        var evidence = DeviceEvidence(host: "192.168.1.96", sources: [.bonjour])
        evidence.serviceTypes = ["_webdavs._tcp"]
        XCTAssertEqual(DeviceClassifier.classify(evidence).kind, .fileServer)
    }

    func testEveryFileServiceTypeMakesAFileServer() {
        for type in ["_smb._tcp", "_webdav._tcp", "_webdavs._tcp", "_afpovertcp._tcp",
                     "_ftp._tcp", "_sftp-ssh._tcp", "_nfs._tcp"] {
            var evidence = DeviceEvidence(host: "192.168.1.10", sources: [.bonjour])
            evidence.serviceTypes = [type]
            XCTAssertEqual(DeviceClassifier.classify(evidence).kind, .fileServer,
                           "\(type) 是文件服务，应当够得上「文件服务器」")
        }
    }


    func testComputerModelBeatsFileService() {
        var evidence = DeviceEvidence(host: "192.168.1.92", sources: [.bonjour])
        evidence.models = ["MacBookAir10,1"]
        evidence.serviceTypes = ["_smb._tcp"]
        let result = DeviceClassifier.classify(evidence)
        XCTAssertEqual(result.kind, .computer)
        XCTAssertTrue(result.reason.contains("MacBookAir10,1"))
    }

    func testServerModelBeatsFileService() {
        var evidence = DeviceEvidence(host: "192.168.1.96", sources: [.bonjour])
        evidence.models = ["Xserve"]
        evidence.serviceTypes = ["_smb._tcp"]
        XCTAssertEqual(DeviceClassifier.classify(evidence).kind, .nas)
    }

    func testServerFeatureWinsAcrossMultipleModels() {
        var evidence = DeviceEvidence(host: "192.168.1.96", sources: [.bonjour])
        evidence.models = ["MacBookAir10,1", "Xserve"]
        XCTAssertEqual(DeviceClassifier.classify(evidence).kind, .nas)
    }


    func testPortEvidenceNeverGrantsDefaultEligibility() {
        var evidence = DeviceEvidence(host: "192.168.1.9", sources: [.arp, .tcpProbe])
        evidence.openPorts = [445, 5005]
        let result = DeviceClassifier.classify(evidence)
        XCTAssertEqual(result.kind, .unknown)
        XCTAssertFalse(result.kind.shownInDefaultList)
        XCTAssertTrue(result.reason.contains("端口"))
    }

    func testARPOnlyIsUnknown() {
        let evidence = DeviceEvidence(host: "192.168.1.7", mac: "02:00:5E:00:00:07", sources: [.arp])
        XCTAssertEqual(DeviceClassifier.classify(evidence).kind, .unknown)
    }

    func testEveryClassificationCarriesAReason() {
        let cases: [DeviceEvidence] = {
            var synology = DeviceEvidence(host: "192.168.1.88", sources: [.synologyDiscovery])
            synology.synology = SynologyResponse(model: "DS1621+")
            var ssdp = DeviceEvidence(host: "192.168.1.89", sources: [.ssdp])
            ssdp.ssdp = SSDPIdentity(manufacturer: "Synology", modelDescription: "Synology NAS")
            var smb = DeviceEvidence(host: "192.168.1.92", sources: [.bonjour])
            smb.serviceTypes = ["_smb._tcp"]
            return [synology, ssdp, smb, DeviceEvidence(host: "192.168.1.7", sources: [.arp])]
        }()
        for evidence in cases {
            XCTAssertFalse(DeviceClassifier.classify(evidence).reason.isEmpty,
                           "\(evidence.host) 的判定必须带依据")
        }
    }


    func testDefaultListKeepsNASAndFileServerOnly() {
        XCTAssertTrue(DeviceKind.nas.shownInDefaultList)
        XCTAssertTrue(DeviceKind.fileServer.shownInDefaultList)
        XCTAssertFalse(DeviceKind.computer.shownInDefaultList)
        XCTAssertFalse(DeviceKind.appliance.shownInDefaultList)
        XCTAssertFalse(DeviceKind.unknown.shownInDefaultList)
    }

    func testUnknownIsTitledAsUnknownRatherThanSomeSpecificKind() {
        XCTAssertEqual(DeviceKind.unknown.title, "未知设备")
    }

    func testFileServerIsTitledAsFileServer() {
        XCTAssertEqual(DeviceKind.fileServer.title, "文件服务器")
    }
}
