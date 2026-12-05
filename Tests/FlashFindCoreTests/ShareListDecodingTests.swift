import XCTest
@testable import FlashFindCore

@MainActor
final class ShareListDecodingTests: XCTestCase {

    func testPlainPathListFromSynologyIsKeptAsIs() {
        let raw: Any = ["/共享A", "/docker"]
        XCTAssertEqual(NASSearchProvider.decodeShares(raw), ["/共享A", "/docker"])
    }

    func testBrandObjectListUsesPathField() {
        let raw: Any = [
            ["name": "A0002", "path": "/A0002", "sourceID": "s1", "sourceName": "OpenList"],
            ["name": "B3603", "path": "/B3603", "sourceID": "s1", "sourceName": "OpenList"],
        ]
        XCTAssertEqual(NASSearchProvider.decodeShares(raw), ["/A0002", "/B3603"])
    }

    func testObjectWithoutPathFallsBackToName() {
        let raw: Any = [["name": "docker"]]
        XCTAssertEqual(NASSearchProvider.decodeShares(raw), ["docker"])
    }

    func testUnusableShapesYieldEmptyRatherThanGarbage() {
        XCTAssertEqual(NASSearchProvider.decodeShares(nil), [])
        XCTAssertEqual(NASSearchProvider.decodeShares("不是列表"), [])
        XCTAssertEqual(NASSearchProvider.decodeShares([["sourceID": "s1"]]), [])
    }
}
