import XCTest
@testable import FlashFindCore

final class NASMasterSwitchTests: XCTestCase {

    func testFreshInstallDefaultsToEnabled() {
        XCTAssertTrue(NASMasterSwitch.resolve(stored: nil, legacy: nil))
    }

    func testExplicitlyDisabledIsRespected() {
        XCTAssertFalse(NASMasterSwitch.resolve(stored: false, legacy: nil))
    }

    func testExplicitlyEnabledIsRespected() {
        XCTAssertTrue(NASMasterSwitch.resolve(stored: true, legacy: nil))
    }

    func testCurrentKeyWinsOverLegacy() {
        XCTAssertTrue(NASMasterSwitch.resolve(stored: true, legacy: false))
        XCTAssertFalse(NASMasterSwitch.resolve(stored: false, legacy: true))
    }

    func testLegacyChoiceIsInherited() {
        XCTAssertFalse(NASMasterSwitch.resolve(stored: nil, legacy: false))
        XCTAssertTrue(NASMasterSwitch.resolve(stored: nil, legacy: true))
    }

    func testStorageKeysMatchConstants() {
        XCTAssertEqual(NASMasterSwitch.storageKey, "ff2.multiNAS.enabled")
        XCTAssertEqual(NASMasterSwitch.legacyKey, "ff2.enabled")
    }

    func testUserDefaultsDistinguishesUnsetFromExplicitFalse() {
        let name = "ff2.test.masterswitch.\(UUID().uuidString)"
        guard let suite = UserDefaults(suiteName: name) else {
            return
        }
        defer { suite.removePersistentDomain(forName: name) }

        XCTAssertNil(suite.object(forKey: NASMasterSwitch.storageKey))
        XCTAssertFalse(suite.bool(forKey: NASMasterSwitch.storageKey),
                       "★ 对不存在的 key，bool(forKey:) 同样返回 false —— 这正是 R01 的由来")
        XCTAssertTrue(NASMasterSwitch.resolve(stored: suite.object(forKey: NASMasterSwitch.storageKey) as? Bool,
                                              legacy: nil))

        suite.set(false, forKey: NASMasterSwitch.storageKey)
        XCTAssertNotNil(suite.object(forKey: NASMasterSwitch.storageKey),
                        "写过 false 之后 object 不能是 nil，否则无法与「没写过」区分")
        XCTAssertFalse(NASMasterSwitch.resolve(stored: suite.object(forKey: NASMasterSwitch.storageKey) as? Bool,
                                               legacy: nil))
    }
}
