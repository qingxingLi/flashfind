import XCTest
@testable import FlashFindCore

@MainActor
final class NASPortResolutionTests: XCTestCase {

    func testAddressWithPortStillYieldsEffectivePort() {
        let config = NASSourceConfig(host: "192.168.1.96:5001", username: "nasuser")
        XCTAssertEqual(config.hostName, "192.168.1.96")
        XCTAssertFalse(config.hasPort)
        XCTAssertEqual(config.effectivePort, 5001)
        XCTAssertTrue(config.hasEffectivePort)
    }

    func testHTTPSURLWithPort() {
        let config = NASSourceConfig(host: "https://192.168.1.96:5001", username: "u")
        XCTAssertEqual(config.hostName, "192.168.1.96")
        XCTAssertEqual(config.effectivePort, 5001)
    }

    func testExplicitPortFieldWins() {
        let config = NASSourceConfig(host: "192.168.1.88:5001", port: 5003, username: "u")
        XCTAssertEqual(config.effectivePort, 5003)
    }

    func testNormalizeHostMovesPortIntoField() {
        var config = NASSourceConfig(host: "192.168.1.96:5001")
        config.normalizeHost()
        XCTAssertEqual(config.host, "192.168.1.96")
        XCTAssertEqual(config.port, 5001)
    }

    func testPortFromHostRejectsJunk() {
        XCTAssertNil(NASSourceConfig.portFromHost("nas.local"))
        XCTAssertNil(NASSourceConfig.portFromHost("192.168.1.96:"))
        XCTAssertNil(NASSourceConfig.portFromHost("192.168.1.96:abc"))
        XCTAssertNil(NASSourceConfig.portFromHost("192.168.1.96:70000"))
        XCTAssertNil(NASSourceConfig.portFromHost("192.168.1.96:0"))
        XCTAssertEqual(NASSourceConfig.portFromHost("disk-station.local:5001"), 5001)
    }

    func testPortFieldParsesWhileTyping() {
        XCTAssertEqual(PortField.parse("5"), 5)
        XCTAssertEqual(PortField.parse("50"), 50)
        XCTAssertEqual(PortField.parse("500"), 500)
        XCTAssertEqual(PortField.parse("5001"), 5001)
    }

    func testPortFieldIgnoresNonDigitsAndRejectsOutOfRange() {
        XCTAssertEqual(PortField.parse("5a0"), 50)
        XCTAssertNil(PortField.parse("abc"))
        XCTAssertNil(PortField.parse(""))
        XCTAssertNil(PortField.parse("0"))
        XCTAssertNil(PortField.parse("70000"))
    }

    func testPortFieldTextRoundTrip() {
        XCTAssertEqual(PortField.text(for: 5001), "5001")
        XCTAssertEqual(PortField.text(for: 0), "")
        XCTAssertEqual(PortField.text(for: 70000), "")
    }

    func testConnectEnabledWhenPortOnlyInAddress() {
        let config = NASSourceConfig(host: "192.168.1.96:5001", username: "nasuser")
        XCTAssertTrue(ConnectButtonState.canConnect(busy: false, host: config.hostName,
                                                    hasPort: config.hasEffectivePort,
                                                    username: config.username,
                                                    hasTypedPassword: true,
                                                    hasStoredPassword: false))
        XCTAssertFalse(ConnectButtonState.canConnect(busy: false, host: config.hostName,
                                                     hasPort: config.hasPort,
                                                     username: config.username,
                                                     hasTypedPassword: true,
                                                     hasStoredPassword: false))
    }

    func testBusyBlocksConnect() {
        XCTAssertFalse(ConnectButtonState.canConnect(busy: true, host: "192.168.1.96",
                                                     hasPort: true, username: "u",
                                                     hasTypedPassword: true, hasStoredPassword: false))
    }

    func testDisabledReasonExplainsMissingPort() {
        let reason = ConnectButtonState.disabledReason(busy: false, host: "192.168.1.96",
                                                       hasPort: false, username: "u",
                                                       hasTypedPassword: true, hasStoredPassword: false)
        XCTAssertNotNil(reason)
        XCTAssertTrue(reason?.contains(":5001") == true)
    }

    func testEndpointDiffersWhenHostChanges() {
        let original = NASSourceConfig(host: "192.168.1.96", port: 5001, username: "nasuser")
        let edited = NASSourceConfig(host: "192.168.1.88", port: 5001, username: "nasuser")
        XCTAssertFalse(original.hasSameEndpoint(as: edited))
    }

    func testEndpointDiffersWhenUsernameChanges() {
        let original = NASSourceConfig(host: "192.168.1.96", port: 5001, username: "nasuser")
        let edited = NASSourceConfig(host: "192.168.1.96", port: 5001, username: "admin")
        XCTAssertFalse(original.hasSameEndpoint(as: edited))
    }

    func testEndpointSameWhenNothingRelevantChanged() {
        let original = NASSourceConfig(host: "192.168.1.96", port: 5001, username: "nasuser")
        let renamed = NASSourceConfig(name: "客厅 NAS", host: "192.168.1.96", port: 5001,
                                      username: "nasuser")
        XCTAssertTrue(original.hasSameEndpoint(as: renamed))
    }

    func testPortChangeDoesNotInvalidateCredential() {
        let original = NASSourceConfig(host: "192.168.1.96", port: 5001, username: "nasuser")
        let edited = NASSourceConfig(host: "192.168.1.96", port: 5003, username: "nasuser")
        XCTAssertTrue(original.hasSameEndpoint(as: edited))
    }
}
