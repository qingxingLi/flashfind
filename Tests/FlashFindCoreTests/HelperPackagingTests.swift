import XCTest

final class HelperPackagingTests: XCTestCase {

    private var packaging: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/Packaging")
    }

    private func plist(_ name: String, file: StaticString = #filePath, line: UInt = #line) -> [String: Any] {
        let url = packaging.appendingPathComponent(name)
        guard let data = try? Data(contentsOf: url) else {
            XCTFail("missing packaging file: \(url.path)", file: file, line: line)
            return [:]
        }
        guard let parsed = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let dict = parsed as? [String: Any] else {
            XCTFail("not a plist dictionary: \(url.path)", file: file, line: line)
            return [:]
        }
        return dict
    }

    func testHelperVersionMatchesTheApp() {
        let app = plist("Info.plist")
        let helper = plist("HelperInfo.plist")
        XCTAssertEqual(helper["CFBundleShortVersionString"] as? String,
                       app["CFBundleShortVersionString"] as? String,
                       "HelperInfo.plist 的短版本必须与 Info.plist 一致；改版本号时两份一起改")
        XCTAssertEqual(helper["CFBundleVersion"] as? String,
                       app["CFBundleVersion"] as? String,
                       "HelperInfo.plist 的构建号必须与 Info.plist 一致；改版本号时两份一起改")
    }

    func testBothVersionKeysAreActuallyFilled() {
        for name in ["Info.plist", "HelperInfo.plist"] {
            let dict = plist(name)
            let short = dict["CFBundleShortVersionString"] as? String ?? ""
            let build = dict["CFBundleVersion"] as? String ?? ""
            XCTAssertFalse(short.trimmingCharacters(in: .whitespaces).isEmpty, "\(name) 缺少短版本")
            XCTAssertFalse(build.trimmingCharacters(in: .whitespaces).isEmpty, "\(name) 缺少构建号")
        }
    }

    func testHelperIdentifierIsDerivedFromTheApp() {
        let appID = plist("Info.plist")["CFBundleIdentifier"] as? String ?? ""
        XCTAssertFalse(appID.isEmpty, "主 Info.plist 缺少 CFBundleIdentifier")
        XCTAssertEqual(plist("HelperInfo.plist")["CFBundleIdentifier"] as? String, appID + ".mcp")
    }

    func testHelperExecutableNameMatchesThePackagedFileName() {
        XCTAssertEqual(plist("HelperInfo.plist")["CFBundleExecutable"] as? String, "flashfind-mcp")
    }

    func testHelperPlistCarriesOnlyBundleIdentityKeys() {
        let expected: Set<String> = [
            "CFBundleIdentifier",
            "CFBundleName",
            "CFBundleExecutable",
            "CFBundlePackageType",
            "CFBundleShortVersionString",
            "CFBundleVersion",
        ]
        XCTAssertEqual(Set(plist("HelperInfo.plist").keys), expected)
    }
}
