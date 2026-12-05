import XCTest
@testable import FlashFindCore

final class AppearanceChoiceTests: XCTestCase {

    func testDefaultIsFollowSystem() {
        XCTAssertEqual(AppearanceChoice.resolve(stored: nil), .system)
        XCTAssertEqual(AppearanceChoice.resolve(stored: ""), .system)
    }

    func testStoredValuesRoundTrip() {
        for choice in AppearanceChoice.allCases {
            XCTAssertEqual(AppearanceChoice.resolve(stored: choice.rawValue), choice,
                           "\(choice.rawValue) 应该能原样读回")
        }
    }

    func testUnknownValueFallsBackToSystem() {
        XCTAssertEqual(AppearanceChoice.resolve(stored: "light-mode"), .system)
        XCTAssertEqual(AppearanceChoice.resolve(stored: "1"), .system)
        XCTAssertEqual(AppearanceChoice.resolve(stored: "深色"), .system)
    }

    func testChoicesAreDistinct() {
        XCTAssertEqual(AppearanceChoice.allCases.count, 3)
        XCTAssertEqual(Set(AppearanceChoice.allCases.map(\.rawValue)).count, 3)
        XCTAssertEqual(Set(AppearanceChoice.allCases.map(\.title)).count, 3)
    }

    func testStorageKeyIsNamespaced() {
        XCTAssertTrue(AppearanceChoice.storageKey.hasPrefix("ff2."))
        XCTAssertFalse(AppearanceChoice.storageKey.isEmpty)
    }
}
