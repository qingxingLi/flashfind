import XCTest
@testable import FlashFindCore

final class ConnectionFailureTextTests: XCTestCase {

    func testHTTP401IsPasswordProblem() {
        let text = ConnectionFailureText.describe(HTTPFailure(status: 401), host: "h", port: 5001)
        XCTAssertEqual(text, "账号或密码不正确")
    }

    func testURLErrorsAreDistinguished() {
        let unreachable = ConnectionFailureText.describe(
            URLError(.cannotConnectToHost), host: "192.168.1.96", port: 5001)
        XCTAssertTrue(unreachable.contains("连不上"), "实际：\(unreachable)")
        XCTAssertTrue(unreachable.contains("192.168.1.96:5001"), "要带上地址与端口")

        let tls = ConnectionFailureText.describe(
            URLError(.serverCertificateUntrusted), host: "h", port: 443)
        XCTAssertTrue(tls.contains("证书"), "实际：\(tls)")

        let timeout = ConnectionFailureText.describe(URLError(.timedOut), host: "h", port: 5001)
        XCTAssertTrue(timeout.contains("超时"), "实际：\(timeout)")
    }

    func testCoreReasonBeatsAnyGuess() {
        let error = FlashFindError.coreFailure(kind: "AuthenticationFailed",
                                               reason: "TLS 握手失败：端口只讲明文 HTTP",
                                               apiCode: nil)
        XCTAssertEqual(ConnectionFailureText.describe(error, host: "h", port: 5001),
                       "TLS 握手失败：端口只讲明文 HTTP")
    }

    func testCoreFailureWithoutReasonIsNotRawKind() {
        for kind in ["TLSRejected", "NeedsOTP", "AuthenticationFailed"] {
            let error = FlashFindError.coreFailure(kind: kind, reason: nil, apiCode: nil)
            let text = ConnectionFailureText.describe(error, host: "h", port: 5001)
            XCTAssertNotEqual(text, kind, "\(kind) 的文案缺失，只剩类型名")
            XCTAssertTrue(text.contains("（错误类型 \(kind)）"),
                          "排查用的类型后缀要保留，实际：\(text)")
        }
    }

    func testLegacyAdminIdentityWordingSurvives() {
        let error = FlashFindError.coreFailure(kind: "UnexpectedAdminIdentity",
                                               reason: nil, apiCode: nil)
        let text = ConnectionFailureText.describe(error, host: "h", port: 5001)
        XCTAssertTrue(text.contains("管理员"), "实际：\(text)")
    }

    func testAllThreeFailurePathsShareWording() {
        for kind in ["SessionExpired", "PermissionDenied", "RateLimited"] {
            let error = FlashFindError.coreFailure(kind: kind, reason: nil, apiCode: nil)
            let connect = ConnectionFailureText.describe(error, host: "h", port: 5001)
            let open = OpenFailureText.describe(error)
            let search = NASSearchFailureText.describe(kind: kind, apiCode: nil)
            XCTAssertEqual(connect, open, "kind=\(kind)：连接与打开文案不一致")
            XCTAssertEqual(open, search, "kind=\(kind)：打开与搜索文案不一致")
        }
    }

    func testFlashFindMessageIsUsedVerbatim() {
        let error = FlashFindError.message("尚未选择搜索位置")
        XCTAssertEqual(ConnectionFailureText.describe(error, host: "h", port: 5001), "尚未选择搜索位置")
    }

    func testNeedsOTPIsRecognisedAsOTPRequired() {
        let error = FlashFindError.coreFailure(kind: "NeedsOTP", reason: nil, apiCode: 403)
        XCTAssertTrue(ConnectionFailureText.isOTPRequired(error))
    }

    func testRejectedOTPIsAlsoRecognised() {
        let error = FlashFindError.coreFailure(kind: "OTPRejected", reason: nil, apiCode: nil)
        XCTAssertTrue(ConnectionFailureText.isOTPRequired(error))
    }

    func testOtherFailuresDoNotTriggerOTPPrompt() {
        for kind in ["AuthenticationFailed", "NetworkFailure", "SessionExpired", "HttpDenied"] {
            let error = FlashFindError.coreFailure(kind: kind, reason: nil, apiCode: nil)
            XCTAssertFalse(ConnectionFailureText.isOTPRequired(error), "\(kind) 不该触发 OTP 弹窗")
        }
        XCTAssertFalse(ConnectionFailureText.isOTPRequired(URLError(.timedOut)))
        XCTAssertFalse(ConnectionFailureText.isOTPRequired(FlashFindError.message("尚未选择搜索位置")))
    }

    func testOTPKindInsideDescriptionStillCounts() {
        struct LegacyError: LocalizedError { var errorDescription: String? { "NeedsOTP" } }
        XCTAssertTrue(ConnectionFailureText.isOTPRequired(LegacyError()))
    }

    func testOTPPromptNamesTheSourceAndExplainsWhy() {
        let text = ConnectionFailureText.otpPromptText(sourceName: "OEC")
        XCTAssertTrue(text.contains("OEC"), "要指出是哪台设备，实际：\(text)")
        XCTAssertTrue(text.contains("每次登录都不一样"), "要说清动态码为什么必须重填，实际：\(text)")
    }

    func testOTPFailureTellsRequiredApartFromRejected() {
        XCTAssertEqual(ConnectionFailureText.otpFailure(
            FlashFindError.coreFailure(kind: "NeedsOTP", reason: nil, apiCode: 403)), .required,
                       "NeedsOTP = 还没填过码")
        XCTAssertEqual(ConnectionFailureText.otpFailure(
            FlashFindError.coreFailure(kind: "OTPRejected", reason: nil, apiCode: 402)), .rejected,
                       "OTPRejected = 刚才那个码不对")
        XCTAssertNil(ConnectionFailureText.otpFailure(
            FlashFindError.coreFailure(kind: "AuthenticationFailed", reason: nil, apiCode: nil)),
                     "密码错不是 OTP 问题")
        XCTAssertNil(ConnectionFailureText.otpFailure(URLError(.timedOut)), "超时不是 OTP 问题")
    }

    func testRejectedOTPPromptSaysTheCodeWasWrong() {
        let text = ConnectionFailureText.otpPromptText(sourceName: "OpenList", failure: .rejected)
        XCTAssertTrue(text.contains("输入错误"), "码错必须直说，实际：\(text)")
        XCTAssertTrue(text.contains("请再次输入"), "要说清下一步是再输一次，实际：\(text)")
        XCTAssertTrue(text.contains("OpenList"), "要指出是哪台设备，实际：\(text)")

        XCTAssertEqual(ConnectionFailureText.otpDialogTitle(for: .rejected),
                       ConnectionFailureText.otpRejectedTitle)
        XCTAssertNotEqual(ConnectionFailureText.otpDialogTitle(for: .rejected),
                          ConnectionFailureText.otpDialogTitle(for: .required),
                          "码错与要码的标题必须不同——NSAlert 里最显眼的是标题，"
                          + "扫一眼就该知道「刚才那个码不对」")
    }

    func testRequiredOTPPromptDoesNotClaimAWrongCode() {
        let text = ConnectionFailureText.otpPromptText(sourceName: "OEC", failure: .required)
        XCTAssertFalse(text.contains("输入错误"), "第一次要码就说「输入错误」是在冤枉用户，实际：\(text)")
        XCTAssertTrue(text.contains("两步验证"), "要说清为什么突然要码，实际：\(text)")
        XCTAssertEqual(ConnectionFailureText.otpDialogTitle(for: nil),
                       ConnectionFailureText.otpDialogTitle,
                       "没失败类型时仍用原本的标题")
    }

    func testRejectedOTPAlertIsWarning() {
        XCTAssertTrue(ConnectionFailureText.otpAlertIsWarning(failure: .rejected))
    }

    func testRequiredOTPAlertIsNotWarning() {
        XCTAssertFalse(ConnectionFailureText.otpAlertIsWarning(failure: .required))
    }

    func testNoFailureAlertIsNotWarning() {
        XCTAssertFalse(ConnectionFailureText.otpAlertIsWarning(failure: nil))
    }

    func testTheOTPRetryHintPointsAtAButtonThatStillExists() {
        XCTAssertFalse(ConnectionFailureText.otpDialogTitle.isEmpty, "弹窗标题不能是空的")
        let hint = ConnectionFailureText.otpRetryHint()
        XCTAssertTrue(hint.contains("「连接」"), "指路只能指界面上确定还在的控件，实际：\(hint)")
        XCTAssertFalse(hint.contains(ConnectionFailureText.otpDialogTitle),
                       "弹窗标题不该再被拼进状态行：怎么说填是弹窗的事，两处各说一遍必然走样")
    }

    func testTheOTPRetryHintSaysWhatToTypeAndHowToComeBack() {
        let hint = ConnectionFailureText.otpRetryHint()
        XCTAssertTrue(hint.contains("6 位数字"), "要说清填什么，实际：\(hint)")
        XCTAssertTrue(hint.contains("再点一次"), "要说清怎么把它叫回来，实际：\(hint)")
    }

    func testOTPRetryHintNamesTheButtonOfThatSurface() {
        XCTAssertTrue(ConnectionFailureText.otpRetryHint().contains("「连接」"),
                      "默认是向导那条路，按钮叫「连接」")
        let sourceRow = ConnectionFailureText.otpRetryHint(buttonTitle: "登录")
        XCTAssertTrue(sourceRow.contains("「登录」"), "来源卡片上按钮叫「登录」，实际：\(sourceRow)")
        XCTAssertFalse(sourceRow.contains("「连接」"),
                       "设置页没有「连接」按钮，说了等于让用户白找")
    }

    func testNewAttemptInvalidatesThePreviousOne() {
        let gate = ConnectionAttemptGate()
        let first = gate.next()
        XCTAssertTrue(gate.isCurrent(first))

        let second = gate.next()
        XCTAssertFalse(gate.isCurrent(first), "旧尝试必须失效，否则会回来写状态")
        XCTAssertTrue(gate.isCurrent(second))
    }

    func testCancelLeavesNoCurrentAttempt() {
        let gate = ConnectionAttemptGate()
        let attempt = gate.next()
        gate.invalidate()
        XCTAssertFalse(gate.isCurrent(attempt))

        let afterCancel = gate.next()
        XCTAssertGreaterThan(afterCancel, attempt)
        XCTAssertTrue(gate.isCurrent(afterCancel))
        XCTAssertFalse(gate.isCurrent(attempt))
    }

    func testAttemptNumbersNeverRepeat() {
        let gate = ConnectionAttemptGate()
        var seen = Set<Int>()
        for _ in 0..<50 { seen.insert(gate.next()) }
        XCTAssertEqual(seen.count, 50, "序号重复会让过期尝试复活")
    }
}

final class AuthorizationPromptTextTests: XCTestCase {

    func testPromptNamesTheFlowAndCarriesTheURL() {
        let url = URL(string: "https://nas.example:5666/signin?client_id=YJNMPJUGA9&code_challenge=abc")!
        let text = ConnectionFailureText.authorizationPromptText(
            sourceName: "飞牛 fnOS", url: url, validFor: 300, rejected: false)
        XCTAssertTrue(text.contains(url.absoluteString), "地址必须完整出现：\(text)")
        XCTAssertTrue(text.contains("5 分钟"), "有效期必须说（过期被拒只会回「没有被接受」）：\(text)")
        XCTAssertTrue(text.contains("授权码"), "要说清交回来的是什么：\(text)")

        XCTAssertFalse(text.contains("输入密码"), "不许往密码上引：\(text)")
    }

    func testPromptSaysBrowserIsAlreadyOpenInsteadOfAskingForAClick() {
        let url = URL(string: "https://nas.example:5666/signin")!
        let text = ConnectionFailureText.authorizationPromptText(
            sourceName: "飞牛 fnOS", url: url, validFor: 300, rejected: false)
        XCTAssertTrue(text.contains("已经在浏览器里打开"),
                      "要说清浏览器已经开了，用户才知道下一步是去浏览器：\(text)")
        XCTAssertFalse(text.contains("点「打开授权页面」"),
                       "浏览器已自动打开，不能再教用户点那个按钮：\(text)")
        XCTAssertTrue(text.contains("粘到下面的输入框"), "要指明码粘到哪：\(text)")
        XCTAssertFalse(text.contains("**"), "NSAlert 正文不认 Markdown，星号会原样显示：\(text)")
    }

    func testRejectedPromptSaysTheCodeWasNotAccepted() {
        let url = URL(string: "https://nas.example:5666/signin")!
        let rejected = ConnectionFailureText.authorizationPromptText(
            sourceName: "飞牛 fnOS", url: url, validFor: 300, rejected: true)
        let first = ConnectionFailureText.authorizationPromptText(
            sourceName: "飞牛 fnOS", url: url, validFor: 300, rejected: false)
        XCTAssertTrue(rejected.contains("没有被接受"), "首句要直说被拒：\(rejected)")
        XCTAssertFalse(first.contains("没有被接受"), "还没交过码时不能先认错：\(first)")
    }

    func testValidityIsRenderedInMinutes() {
        let url = URL(string: "https://nas.example:5666/signin")!
        let text = ConnectionFailureText.authorizationPromptText(
            sourceName: "x", url: url, validFor: 90, rejected: false)
        XCTAssertTrue(text.contains("2 分钟"), "90 秒应写 2 分钟：\(text)")
        XCTAssertFalse(text.contains("90"), "不许把秒数漏出来：\(text)")
    }

    func testCancellationTextTellsHowToComeBack() {
        XCTAssertTrue(ConnectionFailureText.authorizationCancelled.contains("授权"))
        XCTAssertTrue(ConnectionFailureText.authorizationCancelled.contains("再点一次"),
                      "要给一条能行动的路：\(ConnectionFailureText.authorizationCancelled)")
    }
}
