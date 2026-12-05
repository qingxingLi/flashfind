import XCTest
@testable import FlashFindCore

final class OTPEntryPlanTests: XCTestCase {

    func testAskForPasswordFirstWhenNoStoredPassword() {
        let plan = OTPEntryPlan.decide(needsOTP: true, hasStoredPassword: false, otpWasRejected: false)
        guard case .openPasswordWizard(let reason) = plan else {
            return XCTFail("没存密码时光问码没用，应先把用户带去补密码，实际 \(plan)")
        }
        XCTAssertTrue(reason.contains("动态口令"))
    }

    func testPromptCarriesRejectionState() {
        XCTAssertEqual(OTPEntryPlan.decide(needsOTP: true, hasStoredPassword: true, otpWasRejected: false),
                       .prompt(.required))
        XCTAssertEqual(OTPEntryPlan.decide(needsOTP: true, hasStoredPassword: true, otpWasRejected: true),
                       .prompt(.rejected), "码被拒过必须说清是「输入错误」，不能只说设备要码")
    }

    func testNoOTPNeededReconnectsDirectly() {
        XCTAssertEqual(OTPEntryPlan.decide(needsOTP: false, hasStoredPassword: true, otpWasRejected: false),
                       .reconnectWithoutCode)
        XCTAssertEqual(OTPEntryPlan.decide(needsOTP: false, hasStoredPassword: false, otpWasRejected: false),
                       .reconnectWithoutCode, "不需要码时没有密码也走原有向导路线，不在这里拦")
    }
}

@MainActor
final class OTPSessionTests: XCTestCase {

    func testRetriesUntilTheCodeIsAccepted() async {
        var asked: [OTPFailure] = []
        var attempts: [String] = []
        let outcome = await OTPSession().run(
            initial: .required,
            isValid: { true },
            willAsk: { asked.append($0) },
            ask: { _ in asked.count == 1 ? "111111" : "222222" },
            attempt: { code in
                attempts.append(code)
                if attempts.count == 1 { throw FlashFindError.coreFailure(kind: "OTPRejected", reason: nil, apiCode: nil) }
            },
            describeFailure: { _ in "boom" })
        XCTAssertEqual(outcome, .connected)
        XCTAssertEqual(asked, [.required, .rejected], "第二次提示必须说明「码不对」")
        XCTAssertEqual(attempts, ["111111", "222222"])
    }

    func testCancelStopsWithoutFailing() async {
        var attempts = 0
        let outcome = await OTPSession().run(
            initial: .required,
            isValid: { true },
            willAsk: { _ in },
            ask: { _ in nil },
            attempt: { _ in attempts += 1 },
            describeFailure: { _ in "boom" })
        XCTAssertEqual(outcome, .cancelled)
        XCTAssertEqual(attempts, 0, "取消之后不许再拿空码去连")
    }

    func testNonOTPFailureStopsTheLoop() async {
        let outcome = await OTPSession().run(
            initial: .required,
            isValid: { true },
            willAsk: { _ in },
            ask: { _ in "123456" },
            attempt: { _ in throw FlashFindError.coreFailure(kind: "NetworkFailure", reason: nil, apiCode: nil) },
            describeFailure: { _ in "bad password" })
        XCTAssertEqual(outcome, .failed("bad password"))
    }

    func testInvalidationStopsBeforeAskingOrConnecting() async {
        var asked = 0, attempts = 0
        let outcome = await OTPSession().run(
            initial: .required,
            isValid: { false },
            willAsk: { _ in },
            ask: { _ in asked += 1; return "123456" },
            attempt: { _ in attempts += 1 },
            describeFailure: { _ in "boom" })
        XCTAssertEqual(outcome, .invalidated)
        XCTAssertEqual(asked, 0)
        XCTAssertEqual(attempts, 0)
    }
}
