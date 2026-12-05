import XCTest
@testable import FlashFindCore

final class InfoPlistTests: XCTestCase {

    func testEveryBrowsedServiceTypeIsDeclaredInInfoPlist() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let plistURL = root.appendingPathComponent("Resources/Packaging/Info.plist")
        let data = try Data(contentsOf: plistURL)
        let plist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        guard let dict = plist as? [String: Any],
              let declared = dict["NSBonjourServices"] as? [String] else {
            return XCTFail("Info.plist 里读不到 NSBonjourServices，局域网发现会集体哑火")
        }

        for type in NetworkDiscovery.browsedServiceTypes {
            XCTAssertTrue(declared.contains(type),
                          "\(type) 在浏览清单里但没写进 NSBonjourServices，浏览器会查不到它且不报错")
        }
    }
}
