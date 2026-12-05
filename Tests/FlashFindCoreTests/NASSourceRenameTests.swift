import XCTest
@testable import FlashFindCore

@MainActor final class NASSourceRenameTests: XCTestCase {

    func testNormalizedFlattensLineBreaksIntoSingleSpace() {
        XCTAssertEqual(NASSourceRename.normalized("客厅\nNAS"), "客厅 NAS")
        XCTAssertEqual(NASSourceRename.normalized("客厅\r\nNAS"), "客厅 NAS",
                       "\\r\\n 是一个换行，折成两个空格会在名字里平白多一格")
        XCTAssertEqual(NASSourceRename.normalized("客厅\n\nNAS"), "客厅 NAS")
        XCTAssertEqual(NASSourceRename.normalized("客厅\tNAS"), "客厅 NAS")
        XCTAssertEqual(NASSourceRename.normalized("书房\nNAS\r\n备用"), "书房 NAS 备用")
    }

    func testNormalizedKeepsSpacesSoUsersCanTypeThem() {
        XCTAssertEqual(NASSourceRename.normalized("NAS "), "NAS ")
        XCTAssertEqual(NASSourceRename.normalized(" 客厅 NAS"), " 客厅 NAS")
        XCTAssertEqual(NASSourceRename.normalized("客厅  NAS"), "客厅  NAS",
                       "中间连续两个空格是用户自己的排版，不做折叠")
    }

    func testEmptyNameMeansDefault() {
        XCTAssertEqual(NASSourceRename.normalized(""), "")
        var config = NASSourceConfig(id: "A", name: "", host: "nas.example", port: 5001,
                                     username: "u", scopes: ["/share"])
        XCTAssertEqual(config.displayName, config.vendor.title)
        config.name = "   "
        XCTAssertEqual(config.displayName, config.vendor.title, "整串空白也算「用默认名」")
    }

    func testIsRenameComparesStoredText() {
        XCTAssertTrue(NASSourceRename.isRename(stored: "NAS", to: "客厅 NAS"))
        XCTAssertFalse(NASSourceRename.isRename(stored: "NAS", to: "NAS"))
        XCTAssertFalse(NASSourceRename.isRename(stored: "", to: ""))
        XCTAssertFalse(NASSourceRename.isRename(stored: "客厅 NAS", to: "客厅\nNAS"))
    }

    func testIsRenameKeepsTrailingSpaceTyping() {
        XCTAssertTrue(NASSourceRename.isRename(stored: "NAS", to: "NAS "))
        XCTAssertTrue(NASSourceRename.isRename(stored: "NAS ", to: "NAS 01"))
        XCTAssertTrue(NASSourceRename.isRename(stored: "NAS ", to: "NAS"))
    }

    func testRenameIsNotAConnectionChange() {
        let base = NASSourceConfig(id: "A", name: "NAS", host: "nas.example", port: 5001,
                                   username: "u", scopes: ["/share", "/photo"])
        var renamed = base
        renamed.name = "客厅 NAS"
        XCTAssertTrue(base.hasSameConnection(as: renamed),
                      "只改名字不该被当成换设备——那会 disconnect 已登录的会话")
        XCTAssertFalse(base == renamed, "整体相等仍应判为不同（名字确实是配置的一部分）")
    }

    func testConnectionFieldChangesAreDetected() {
        let base = NASSourceConfig(id: "A", name: "NAS", host: "nas.example", port: 5001,
                                   username: "u", scopes: ["/share"])
        var variants: [(String, NASSourceConfig)] = []
        var v = base; v.host = "other.example";      variants.append(("地址", v))
        v = base; v.port = 5002;                     variants.append(("端口", v))
        v = base; v.username = "other";              variants.append(("账号", v))
        v = base; v.scopes = ["/share", "/photo"];   variants.append(("搜索位置", v))
        v = base; v.vendor = .qnap;                  variants.append(("类型", v))
        v = base; v.usePlainHTTP = true;             variants.append(("协议", v))
        v = base; v.enabled = false;                 variants.append(("开关", v))
        v = base; v.id = "B";                        variants.append(("ID", v))
        for (label, changed) in variants {
            XCTAssertFalse(base.hasSameConnection(as: changed),
                           "\(label) 变了却仍被当成同一条连接：会继续拿旧会话去用新参数")
        }
    }
}
