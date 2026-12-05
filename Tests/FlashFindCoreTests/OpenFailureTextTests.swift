import XCTest
@testable import FlashFindCore

final class OpenFailureTextTests: XCTestCase {

    func testMountUnreachableKeepsItsOwnReason() {
        let error = SMBMountService.MountError.unreachable(
            "无法访问 192.168.1.96 的 445 端口（可能不在同一网络）",
            smbURL: "smb://192.168.1.96/示例共享")
        let text = OpenFailureText.describe(error)
        XCTAssertTrue(text.contains("445"), "应保留端口这个关键线索，实际：\(text)")
    }

    func testMountErrorExposesManualConnectURL() {
        let reachable = SMBMountService.MountError.needsCredential("需要登录", smbURL: "smb://h/s")
        XCTAssertEqual(OpenFailureText.manualConnectURL(reachable), "smb://h/s")
        XCTAssertNil(OpenFailureText.manualConnectURL(SMBMountService.MountError.invalidTarget))
    }

    func testFlashFindMessageIsUsedVerbatim() {
        let error = FlashFindError.message("尚未连接共享 示例共享。请先在 Finder 里连接。")
        XCTAssertEqual(OpenFailureText.describe(error),
                       "尚未连接共享 示例共享。请先在 Finder 里连接。")
    }

    func testCoreFailureIsNotShownAsRawKind() {
        let error = FlashFindError.coreFailure(kind: "AuthenticationFailed", reason: nil, apiCode: nil)
        let text = OpenFailureText.describe(error)
        XCTAssertNotEqual(text, "AuthenticationFailed", "主句缺失，只剩 kind")
        XCTAssertTrue(text.hasPrefix("账号或密码被设备拒绝"),
                      "应以中文主句开头，实际：\(text)")
        XCTAssertTrue(text.contains("（错误类型 AuthenticationFailed）"),
                      "排查用的类型后缀要保留，实际：\(text)")
    }

    func testCoreFailurePrefersCoreReason() {
        let error = FlashFindError.coreFailure(kind: "TLSRejected",
                                               reason: "TLS 握手失败：证书已过期",
                                               apiCode: nil)
        XCTAssertEqual(OpenFailureText.describe(error), "TLS 握手失败：证书已过期")
    }

    func testOpenAndSearchFailuresShareTheSameWording() {
        for kind in ["SessionExpired", "PermissionDenied", "RateLimited", "NetworkFailure"] {
            let openText = OpenFailureText.describe(
                FlashFindError.coreFailure(kind: kind, reason: nil, apiCode: nil))
            let searchText = NASSearchFailureText.describe(kind: kind, apiCode: nil)
            XCTAssertEqual(openText, searchText, "kind=\(kind) 两条链路文案不一致")
        }
    }

    func testCoreFailureStillCarriesApiCode() {
        let error = FlashFindError.coreFailure(kind: "ApiError", reason: nil, apiCode: 119)
        XCTAssertTrue(OpenFailureText.describe(error).contains("119"),
                      "应带出设备错误码，实际：\(OpenFailureText.describe(error))")
    }

    func testUnknownErrorFallsBackToLocalizedDescription() {
        struct Weird: LocalizedError { var errorDescription: String? { "某种系统错误" } }
        XCTAssertEqual(OpenFailureText.describe(Weird()), "某种系统错误")
    }

    func testBannerReturnsBothParts() {
        let error = SMBMountService.MountError.unreachable("端口不通", smbURL: "smb://h/s")
        let banner = OpenFailureText.banner(error)
        XCTAssertEqual(banner.message, "端口不通")
        XCTAssertEqual(banner.smbURL, "smb://h/s")

        let plain = OpenFailureText.banner(FlashFindError.message("文件已删除"))
        XCTAssertEqual(plain.message, "文件已删除")
        XCTAssertNil(plain.smbURL)
    }
}
