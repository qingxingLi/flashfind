import XCTest
@testable import FlashFindCore

final class NASProtocolChoiceTests: XCTestCase {


    func testChoiceMapsBothWaysToPlainHTTPFlag() {
        XCTAssertEqual(NASProtocolChoice(usesPlainHTTP: false), .https,
                       "不加密就是加密连接")
        XCTAssertEqual(NASProtocolChoice(usesPlainHTTP: true), .plainHTTP,
                       "要明文就是明文连接")

        XCTAssertFalse(NASProtocolChoice.https.usesPlainHTTP,
                       "加密连接不能被当成明文")
        XCTAssertTrue(NASProtocolChoice.plainHTTP.usesPlainHTTP,
                      "明文连接必须被当成明文")
    }

    func testTheTwoChoicesAreOpposites() {
        XCTAssertNotEqual(NASProtocolChoice.https.usesPlainHTTP,
                           NASProtocolChoice.plainHTTP.usesPlainHTTP)
        XCTAssertFalse(NASProtocolChoice.allCases.allSatisfy(\.usesPlainHTTP),
                       "不可能两个选项都是明文")
        XCTAssertFalse(NASProtocolChoice.allCases.allSatisfy { !$0.usesPlainHTTP },
                       "不可能两个选项都是加密")
    }

    func testTitlesNameTheProtocolItselfNotAnAction() {
        XCTAssertEqual(NASProtocolChoice.https.title, "加密 HTTPS")
        XCTAssertEqual(NASProtocolChoice.plainHTTP.title, "明文 HTTP")

        for choice in NASProtocolChoice.allCases {
            XCTAssertFalse(choice.title.hasPrefix("使用"),
                           "选项名不该写成动作句式「使用…」，那正是反向开关的成因：\(choice.title)")
        }
    }

    func testTheTwoTitlesAreDistinguishable() {
        let titles = NASProtocolChoice.allCases.map(\.title)
        XCTAssertEqual(Set(titles).count, titles.count, "两个选项的名字不能重复")
        for (a, b) in [(titles[0], titles[1])] {
            XCTAssertNotEqual(a, b)
            XCTAssertTrue(a.contains("加密") || b.contains("加密"))
            XCTAssertTrue(a.contains("明文") || b.contains("明文"))
        }
    }

    func testExactlyTwoChoices() {
        XCTAssertEqual(NASProtocolChoice.allCases.count, 2)
        XCTAssertEqual(Set(NASProtocolChoice.allCases).count, 2)
    }


    func testSourceConfigResolvesToExactlyOneChoice() {
        var config = NASSourceConfig()
        config.vendor = .webdav
        config.usePlainHTTP = nil
        XCTAssertFalse(config.usesPlainHTTP,
                       "WebDAV 的品牌默认是加密")
        XCTAssertEqual(NASProtocolChoice(usesPlainHTTP: config.usesPlainHTTP), .https)

        config.usePlainHTTP = true
        XCTAssertEqual(NASProtocolChoice(usesPlainHTTP: config.usesPlainHTTP), .plainHTTP)

        config.usePlainHTTP = false
        XCTAssertEqual(NASProtocolChoice(usesPlainHTTP: config.usesPlainHTTP), .https)
    }

    func testSynologyDoesNotOfferTheProtocolChoice() {
        XCTAssertFalse(NASSourceConfig.Vendor.synology.allowsPlainHTTPChoice)
    }
}
