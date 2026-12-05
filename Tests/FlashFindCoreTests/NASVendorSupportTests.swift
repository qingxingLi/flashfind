import XCTest
@testable import FlashFindCore

final class NASVendorSupportTests: XCTestCase {

    func testAdapterStatusKeepsRetiredSeparateFromNeverPorted() {

        for vendor in [NASSourceConfig.Vendor.synology, .webdav, .fnos] {
            XCTAssertEqual(vendor.adapterStatus, .deviceVerified, "\(vendor.title) 应已真机验证")
        }

        for vendor in [NASSourceConfig.Vendor.qnap, .ugreen] {
            XCTAssertEqual(vendor.adapterStatus, .portedUnverified, "\(vendor.title) 应为「已接入未验证」")
        }
        for vendor in [NASSourceConfig.Vendor.smb, .generic] {
            XCTAssertEqual(vendor.adapterStatus, .notPorted, "\(vendor.title) 应为「未接入」")
        }

        for vendor in NASSourceConfig.Vendor.allCases {
            XCTAssertNotEqual(vendor.adapterStatus, .retired,
                              "\(vendor.title) 被标成已下线，supportMessage 与选型文案必须同步改回「试过、证伪」口径")
        }
    }

    func testFnOSIsFullySupportedAndSaysItIsNotPasswordLogin() {
        let vendor = NASSourceConfig.Vendor.fnos
        let message = vendor.supportMessage
        XCTAssertFalse(message.contains("下线"),
                       "飞牛已接入并验证，不能再告诉用户适配器下线了：\(message)")
        XCTAssertFalse(message.contains("没在真机上验证过"),
                       "飞牛已是正式来源，不该再说未验证：\(message)")
        XCTAssertTrue(message.contains("原生搜索"),
                      "飞牛有服务端文件名索引，说明里应讲这项能力：\(message)")

        XCTAssertTrue(vendor.serviceHint.contains("浏览器"),
                      "必须说明要开浏览器授权：\(vendor.serviceHint)")
        XCTAssertTrue(vendor.serviceHint.contains("没有账号密码"),
                      "必须明说没有密码直连这条路：\(vendor.serviceHint)")
    }

    func testPortedUnverifiedMessageIsHonest() {
        for vendor in [NASSourceConfig.Vendor.qnap, .ugreen] {
            let message = vendor.supportMessage
            XCTAssertTrue(message.contains("已经接进闪寻"), "\(vendor.title) 应说明适配器已接入：\(message)")
            XCTAssertTrue(message.contains("没在真机上验证过"),
                          "\(vendor.title) 必须说清未真机验证：\(message)")
        }
    }

    func testWebDAVVerifiedButHasNoServerSearch() {
        let vendor = NASSourceConfig.Vendor.webdav
        XCTAssertEqual(vendor.adapterStatus, .deviceVerified)
        XCTAssertTrue(vendor.hasAdapter)
        XCTAssertFalse(vendor.hasNativeSearch, "WebDAV 没有服务端搜索")
        XCTAssertFalse(vendor.nativelySupported, "已验证 ≠ 原生搜索可用")
        XCTAssertTrue(vendor.supportMessage.contains("不提供服务端搜索"),
                      "必须说明搜索受限：\(vendor.supportMessage)")
    }

    func testNativeSearchVerifiedVendorsAreExactlyTheThreeFormalOnes() {
        let actual = Set(NASSourceConfig.Vendor.allCases
            .filter { $0.adapterStatus == .deviceVerified && $0.hasNativeSearch }
            .map(\.rawValue))
        XCTAssertEqual(actual, ["synology", "fnos", "openlist"],
                       "已验证且有原生搜索的品牌集合变了，需同步核对证据：\(actual.sorted())")
    }

    func testConnectGateUsesHasAdapterNotNativeSupport() {

        for vendor in [NASSourceConfig.Vendor.qnap, .ugreen] {
            XCTAssertTrue(vendor.hasAdapter, "\(vendor.title) 已接适配器，应允许连接")
            XCTAssertFalse(vendor.nativelySupported, "\(vendor.title) 尚未真机验证，不是 native")
        }

        XCTAssertTrue(NASSourceConfig.Vendor.webdav.hasAdapter)
        XCTAssertFalse(NASSourceConfig.Vendor.webdav.nativelySupported,
                       "已验证 ≠ 有原生搜索")
        XCTAssertFalse(NASSourceConfig.Vendor.generic.hasAdapter)
        XCTAssertFalse(NASSourceConfig.Vendor.smb.hasAdapter)

        XCTAssertTrue(NASSourceConfig.Vendor.fnos.hasAdapter)
        XCTAssertTrue(NASSourceConfig.Vendor.fnos.nativelySupported,
                      "飞牛已真机验证且有服务端搜索，应算 native")

        for including in [false, true] {
            let listed = ExperimentalSources.vendors(includingExperimental: including)
            XCTAssertTrue(listed.contains(.fnos),
                          "飞牛已转正，实验开关=\(including) 时都该在选型里")
            XCTAssertEqual(listed.filter { $0 == .fnos }.count, 1,
                           "实验开关打开后不该把飞牛重复追加一次")
        }
    }

    func testNativelySupportedVendorsAreExactlyTheThreeFormalOnes() {
        XCTAssertEqual(NASSourceConfig.Vendor.allCases.filter(\.nativelySupported),
                       [.synology, .fnos, .openlist])
    }

    func testSynologyIsNativelySupportedAndQnapUgreenGenericAreNot() {
        XCTAssertTrue(NASSourceConfig.Vendor.synology.nativelySupported)
        XCTAssertFalse(NASSourceConfig.Vendor.qnap.nativelySupported)
        XCTAssertFalse(NASSourceConfig.Vendor.ugreen.nativelySupported)
        XCTAssertFalse(NASSourceConfig.Vendor.generic.nativelySupported)
    }

    func testWizardOffersTheThreeFormalVendors() {
        XCTAssertEqual(NASSourceConfig.Vendor.selectableVendors, [.synology, .fnos, .openlist])
        XCTAssertEqual(NASSourceConfig.Vendor.allCases.count, 8,
                       "撤下选型不该删枚举项，否则已保存的旧配置会解不出来")
    }

    func testFormalVendorsEachHaveTheirOwnMark() {
        XCTAssertEqual(NASSourceConfig.Vendor.selectableVendors.compactMap(\.mark),
                       [.synology, .fnos, .openlist],
                       "正式开放的三家必须有专属标记，顺序与卡片一致")

        for vendor in NASSourceConfig.Vendor.selectableVendors {
            XCTAssertNotNil(vendor.mark, "\(vendor.title) 在正式列表里，却没有品牌标记")
        }

        let marks = NASSourceConfig.Vendor.allCases.compactMap(\.mark)
        XCTAssertEqual(Set(marks).count, marks.count, "两个品牌共用了同一个标记")
    }

    func testSynologyUserFacingCopyHasNoQALanguage() {
        let vendor = NASSourceConfig.Vendor.synology
        for text in [vendor.supportMessage, vendor.serviceHint] {
            for banned in ["真机", "已接入", "接进闪寻", "上游", "移植", "校准"] {
                XCTAssertFalse(text.contains(banned),
                               "群晖文案不该出现「\(banned)」：\(text)")
            }
        }
    }

    func testSynologyHintNoLongerPointsAtRemovedWebDAVOption() {
        let hint = NASSourceConfig.Vendor.synology.serviceHint
        XCTAssertFalse(hint.contains("WebDAV"),
                       "群晖指引不该再提已撤下的 WebDAV 选项：\(hint)")
    }

    func testPendingVendorMessageNamesUpstreamAdapter() {
        for vendor in NASSourceConfig.Vendor.allCases {
            let message = vendor.supportMessage
            XCTAssertFalse(message.isEmpty, "\(vendor.title) 缺少接入状态说明")

            XCTAssertFalse(message.contains("走群晖 DSM 接口"), "\(vendor.title)：\(message)")
            XCTAssertFalse(message.contains("只支持群晖"), "\(vendor.title)：\(message)")
            guard vendor.adapterStatus == .notPorted else { continue }
            if let adapter = vendor.upstreamAdapter {
                XCTAssertTrue(message.contains("还没接进闪寻"), "\(vendor.title)：\(message)")
                XCTAssertTrue(message.contains(adapter),
                              "\(vendor.title) 的说明里应点名上游适配器 \(adapter)：\(message)")
            } else {

                XCTAssertTrue(message.contains("保存"), "\(vendor.title)：\(message)")
            }
        }
    }

    func testDefaultSchemePerVendor() {
        for vendor in [NASSourceConfig.Vendor.qnap, .fnos, .ugreen] {
            XCTAssertTrue(vendor.defaultInsecureHTTP, "\(vendor.title) 管理口出厂即明文")
        }
        for vendor in [NASSourceConfig.Vendor.synology, .webdav] {
            XCTAssertFalse(vendor.defaultInsecureHTTP, "\(vendor.title) 默认走 https")
        }
    }

    func testVendorListCoversUpstreamStorageSources() {
        let raws = Set(NASSourceConfig.Vendor.allCases.map(\.rawValue))
        for expected in ["synology", "qnap", "ugreen", "fnos", "webdav", "smb"] {
            XCTAssertTrue(raws.contains(expected), "缺少上游已有适配器的类型：\(expected)")
        }
    }
}

final class VendorSupportMessageTests: XCTestCase {

    func testFnOSSupportMessageIsProductTone() {
        let message = NASSourceConfig.Vendor.fnos.supportMessage
        XCTAssertFalse(message.contains("下线"), "不能再提下线：\(message)")
        XCTAssertFalse(message.contains("可以先连试试"),
                       "飞牛已是正式来源，不该再用「先试试」的口吻：\(message)")
        XCTAssertTrue(message.contains("原生搜索"),
                      "应讲它能做什么：\(message)")
    }

    func testFnOSMessageIsNeitherNotPortedNorRetired() {
        let message = NASSourceConfig.Vendor.fnos.supportMessage
        XCTAssertFalse(message.contains("还没接进闪寻"),
                       "适配器已经在那儿了，说成「还没接」会让人白等：\(message)")
        XCTAssertFalse(message.contains("下线"), "没有下线这件事：\(message)")
    }

    func testUnverifiedVendorsStillInviteARetry() {
        for vendor in [NASSourceConfig.Vendor.qnap, .ugreen] {
            XCTAssertTrue(vendor.supportMessage.contains("可以先连试试"),
                          "\(vendor.title)：\(vendor.supportMessage)")
        }
    }
}
