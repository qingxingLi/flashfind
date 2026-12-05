import XCTest
@testable import FlashFindCore

final class SynologyDiscoveryPacketTests: XCTestCase {

    private let ds1621Hex = """
    1234567853594e4f191130323a30303a35653a30303a30303a38381204c0a80158100400000000\
    1304ffffff001804010000001504727272721404c0a80101a30400000000010402000000110a46\
    414b454e41533030311e04c0a8015cc00d46414b45303030303030303031730a46414b45303030\
    303939a40400000201a6047800000050005200540400000000560058005a005c00510053005504\
    00000000570059005b005d00a704010000004804010000004904f94f01007705372e332e329004\
    0400000078074453313632312b701473796e6f6c6f67795f76313030305f313632312bc1034453\
    4d8004000000007b040000000071040100000075048a13000076048b130000b008bf0200000000\
    0000b1080000000000000000b8088500000000000000b9080000000000000000
    """

    private let ds124Hex = """
    1234567853594e4f191130323a30303a35653a30303a30303a39361204c0a801601004000000\
    001304ffffff001804010000001504727272721404c0a80101a3040000000001040200000011\
    0d64656d6f2d73796e6f6c6f67791e04c0a8015cc00d46414b45303030303030303032730a4e46\
    4b45444d30303032a40400000201a6047800000050005200540400000000560058005a005c00\
    51005300550400000000570059005b005d00a704010000004804010000004904661c01007705\
    372e322e3290040000000078054453313234701773796e6f6c6f67795f72746431363139625f\
    6473313234c10344534d8004000000007b040000000071040000000075048813000076048913\
    0000b0083f02000000000000b1080000000000000000b8080300000000000000b90800000000\
    00000000
    """

    private func data(fromHex hex: String) -> Data {
        var result = Data()
        var iterator = hex.makeIterator()
        while let high = iterator.next(), let low = iterator.next() {
            guard let byte = UInt8(String([high, low]), radix: 16) else { continue }
            result.append(byte)
        }
        return result
    }


    func testBuildQueryIsTheMinimalTwentyBytePacket() {
        let query = SynologyDiscoveryPacket.buildQuery()
        XCTAssertEqual(query.count, 20)
        XCTAssertEqual(query.prefix(8), SynologyDiscoveryPacket.magic)
        let expected = Data([0x12, 0x34, 0x56, 0x78, 0x53, 0x59, 0x4E, 0x4F,
                             0xA4, 0x04, 0x00, 0x00, 0x02, 0x01,
                             0x01, 0x04, 0x01, 0x00, 0x00, 0x00])
        XCTAssertEqual(query, expected)
    }


    func testParseRealDS1621PlusResponse() throws {
        let response = try XCTUnwrap(
            SynologyDiscoveryPacket.parseResponse(data(fromHex: ds1621Hex), responderAddress: "192.168.1.88"))
        XCTAssertEqual(response.model, "DS1621+")
        XCTAssertEqual(response.serial, "FAKE000000001")
        XCTAssertEqual(response.mac, "02:00:5E:00:00:88")
        XCTAssertEqual(response.serverName, "FAKENAS001")
        XCTAssertEqual(response.ip, "192.168.1.88")
        XCTAssertEqual(response.netmask, "255.255.255.0")
        XCTAssertEqual(response.gateway, "192.168.1.1")
        XCTAssertEqual(response.clientIPSeenByNAS, "192.168.1.92")
        XCTAssertEqual(response.dsmVersion, "7.3.2")
        XCTAssertEqual(response.dsmBuild, 86009)
        XCTAssertEqual(response.platform, "synology_v1000_1621+")
        XCTAssertEqual(response.product, "DSM")
        XCTAssertEqual(response.shortSerialFragment, "FAKE000099")
        XCTAssertEqual(response.state, 1, "1 = Ready")
        XCTAssertEqual(response.ipAssignment, 1, "1 = 手动")
        XCTAssertEqual(response.dsmHTTPPort, 5002, "这台把 DSM 开在非标准口 5002/5003")
        XCTAssertEqual(response.dsmHTTPSPort, 5003)
        XCTAssertEqual(response.packetType, 2, "2 = 响应")
        XCTAssertEqual(response.responderAddress, "192.168.1.88")
        XCTAssertFalse(response.encrypted)
    }

    func testParseRealDS124Response() throws {
        let response = try XCTUnwrap(
            SynologyDiscoveryPacket.parseResponse(data(fromHex: ds124Hex), responderAddress: "192.168.1.96"))
        XCTAssertEqual(response.model, "DS124")
        XCTAssertEqual(response.serial, "FAKE000000002")
        XCTAssertEqual(response.mac, "02:00:5E:00:00:96")
        XCTAssertEqual(response.serverName, "demo-synology")
        XCTAssertEqual(response.dsmVersion, "7.2.2")
        XCTAssertEqual(response.dsmBuild, 72806)
        XCTAssertEqual(response.platform, "synology_rtd1619b_ds124")
        XCTAssertEqual(response.dsmHTTPPort, 5000)
        XCTAssertEqual(response.dsmHTTPSPort, 5001)
    }

    func testBuildNumberIsNumericNotText() throws {
        let response = try XCTUnwrap(
            SynologyDiscoveryPacket.parseResponse(data(fromHex: ds1621Hex)))
        XCTAssertEqual(response.dsmBuild, 86009)
    }

    func testEightByteNumericFieldDoesNotBreakTheWalk() throws {
        let response = try XCTUnwrap(
            SynologyDiscoveryPacket.parseResponse(data(fromHex: ds1621Hex)))
        XCTAssertEqual(response.dsmHTTPPort, 5002)
        XCTAssertEqual(response.dsmHTTPSPort, 5003)
    }


    func testQueryEchoIsDropped() {
        let query = SynologyDiscoveryPacket.buildQuery()
        XCTAssertNil(SynologyDiscoveryPacket.parseResponse(query),
                     "packet_type == 1 的是 query 不是响应")
    }

    func testEncryptedMagicIsRecognizedAsSynology() {
        var packet = SynologyDiscoveryPacket.encryptedMagic
        packet.append(contentsOf: [0x01, 0x04, 0x02, 0x00, 0x00, 0x00])
        let response = try? XCTUnwrap(SynologyDiscoveryPacket.parseResponse(packet))
        XCTAssertNotNil(response)
        XCTAssertEqual(response?.encrypted, true)
        XCTAssertNil(response?.model, "加密报文里没有可读字段")
    }

    func testForeignOrShortPacketsReturnNil() {
        XCTAssertNil(SynologyDiscoveryPacket.parseResponse(Data()))
        XCTAssertNil(SynologyDiscoveryPacket.parseResponse(Data([0x12, 0x34])))
        XCTAssertNil(SynologyDiscoveryPacket.parseResponse(Data("GET / HTTP/1.1\r\n\r\n".utf8)))
        let bare = SynologyDiscoveryPacket.parseResponse(SynologyDiscoveryPacket.magic)
        XCTAssertNil(bare?.model)
    }

    func testTruncatedPacketKeepsParsedFields() throws {
        let full = data(fromHex: ds1621Hex)
        let cut = full.prefix(120)
        let response = try XCTUnwrap(SynologyDiscoveryPacket.parseResponse(Data(cut)))
        XCTAssertEqual(response.mac, "02:00:5E:00:00:88")
        XCTAssertEqual(response.serverName, "FAKENAS001")
        XCTAssertEqual(response.serial, "FAKE000000001", "serial 落在前 120 字节里，截到这儿还保得住")
        XCTAssertNil(response.model, "model(0x78) 在后半段，被截掉了就是没有——不许猜")
    }

    func testUnknownFieldIDsAreIgnored() throws {
        var packet = SynologyDiscoveryPacket.magic
        packet.append(contentsOf: [0x99, 0x03, 0xAA, 0xBB, 0xCC])
        packet.append(contentsOf: [0x78, 0x06])
        packet.append(Data("DS923+".utf8))
        let response = try XCTUnwrap(SynologyDiscoveryPacket.parseResponse(packet))
        XCTAssertEqual(response.model, "DS923+")
    }

    func testEmptyStringFieldBecomesNil() throws {
        var packet = SynologyDiscoveryPacket.magic
        packet.append(contentsOf: [0x01, 0x04, 0x02, 0x00, 0x00, 0x00])
        packet.append(contentsOf: [0x78, 0x00])
        let response = try XCTUnwrap(SynologyDiscoveryPacket.parseResponse(packet))
        XCTAssertNil(response.model)
        XCTAssertEqual(response.packetType, 2)
    }

    func testPortsAreLittleEndianU32() throws {
        var packet = SynologyDiscoveryPacket.magic
        packet.append(contentsOf: [0x01, 0x04, 0x02, 0x00, 0x00, 0x00])
        packet.append(contentsOf: [0x76, 0x04, 0x8B, 0x13, 0x00, 0x00])
        let response = try XCTUnwrap(SynologyDiscoveryPacket.parseResponse(packet))
        XCTAssertEqual(response.dsmHTTPSPort, 5003)
    }

    func testResponderAddressIsRecordedSeparatelyFromSelfReportedIP() throws {
        let response = try XCTUnwrap(
            SynologyDiscoveryPacket.parseResponse(data(fromHex: ds1621Hex), responderAddress: "192.168.3.4"))
        XCTAssertEqual(response.ip, "192.168.1.88", "自报 IP")
        XCTAssertEqual(response.responderAddress, "192.168.3.4", "报文源")
    }
}
