import XCTest
@testable import FlashFindCore

final class AuthorizeCodeFieldTests: XCTestCase {

    private var allVendors: [NASSourceConfig.Vendor] {
        NASSourceConfig.Vendor.allCases
    }

    func testOnlyBrowserAuthorizationVendorsGetTheField() {
        for vendor in allVendors {
            XCTAssertEqual(AuthorizeCodeField.isInline(for: vendor),
                           vendor == .fnos,
                           "\(vendor) 是否该有授权码输入框判错了")
        }
    }

    func testNormalizeTrimsSurroundingWhitespaceAndNewlines() {
        XCTAssertEqual(AuthorizeCodeField.normalize("  abc123\n"), "abc123")
        XCTAssertEqual(AuthorizeCodeField.normalize("\nabc123\r\n"), "abc123")
        XCTAssertEqual(AuthorizeCodeField.normalize("abc123"), "abc123")
        XCTAssertEqual(AuthorizeCodeField.normalize("ab c1"), "ab c1")
    }

    func testBlankBecomesNilSoItIsNotSentAsAnEmptyCode() {
        XCTAssertNil(AuthorizeCodeField.optional("   \n "))
        XCTAssertNil(AuthorizeCodeField.optional(""))
        XCTAssertEqual(AuthorizeCodeField.optional(" code-123 "), "code-123")
    }


    func testInlinePromptPointsAtTheFormFieldsThatActuallyExist() {
        let text = ConnectionFailureText.authorizeInlinePrompt(
            sourceName: "书房 NAS", rejected: false, validFor: 300)
        XCTAssertTrue(text.contains("浏览器") && text.contains("打开"), "要说浏览器已经开了：\(text)")
        XCTAssertTrue(text.contains("「授权码」框"), "要指到表单里那一格：\(text)")
        XCTAssertTrue(text.contains("「连接」"), "要说清下一步点哪个按钮：\(text)")
        XCTAssertTrue(text.contains("5 分钟"), "有效期要说：\(text)")
        XCTAssertFalse(text.contains("重新打开授权页面"),
                       "不许把用户指去内联界面上不存在的按钮：\(text)")
        XCTAssertFalse(text.contains("**"), "状态行是纯文本，不许出现 Markdown 记号")
    }

    func testRejectedWordingSaysTheCodeWasNotAccepted() {
        let ok = ConnectionFailureText.authorizeInlinePrompt(sourceName: "NAS", rejected: false,
                                                             validFor: 300)
        let rejected = ConnectionFailureText.authorizeInlinePrompt(sourceName: "NAS", rejected: true,
                                                                   validFor: 300)
        XCTAssertTrue(rejected.contains("没有被接受"), "实际：\(rejected)")
        XCTAssertFalse(ok.contains("没有被接受"), "第一次拿码就说被拒，会让人以为已经错过一步")
    }

    func testValidityNeverRoundsDownToZeroMinutes() {
        let text = ConnectionFailureText.authorizeInlinePrompt(sourceName: "NAS", rejected: false,
                                                               validFor: 20)
        XCTAssertTrue(text.contains("1 分钟"), "实际：\(text)")
    }


    func testHintsNeverCarryMarkdownAsterisks() {
        var texts: [String] = []
        for vendor in allVendors {
            texts.append(vendor.supportMessage)
            texts.append(vendor.serviceHint)
        }
        texts.append(PlainHTTPRetryOffer.message(reason: "TLS 握手失败"))
        for rejected in [false, true] {
            texts.append(ConnectionFailureText.authorizeInlinePrompt(
                sourceName: "NAS", rejected: rejected, validFor: 300))
            texts.append(ConnectionFailureText.authorizationPromptText(
                sourceName: "NAS", url: URL(string: "https://nas.local:5666/oauth")!,
                validFor: 300, rejected: rejected))
        }
        for text in texts {
            XCTAssertFalse(text.contains("**"), "纯文本里出现 Markdown 记号，用户会看到星号：\(text)")
        }
    }
}
