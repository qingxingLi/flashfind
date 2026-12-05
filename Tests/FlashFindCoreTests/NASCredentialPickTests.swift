import XCTest
@testable import FlashFindCore

final class NASCredentialPickTests: XCTestCase {


    func testTypedPasswordWins() {
        let picked = NASCredentialPick.pick(typedPassword: "typed",
                                            storedPassword: "stored",
                                            otp: nil)
        XCTAssertEqual(picked?.password, "typed", "手输的密码优先")
    }

    func testStoredPasswordUsedWhenFieldIsEmpty() {
        let picked = NASCredentialPick.pick(typedPassword: "",
                                            storedPassword: "stored",
                                            otp: nil)
        XCTAssertEqual(picked?.password, "stored", "框里没输就该用钥匙串里那把")
    }

    func testNothingAvailableReturnsNil() {
        XCTAssertNil(NASCredentialPick.pick(typedPassword: "", storedPassword: nil, otp: nil))
        XCTAssertNil(NASCredentialPick.pick(typedPassword: "", storedPassword: "", otp: nil),
                     "空串不是一把密码")
    }


    func testStoredPasswordStillCarriesTheOTP() {
        let picked = NASCredentialPick.pick(typedPassword: "",
                                            storedPassword: "stored",
                                            otp: "123456")
        XCTAssertEqual(picked?.password, "stored")
        XCTAssertEqual(picked?.otp, "123456",
                       "钥匙串那条路丢了动态码 ⇒ 重连不带码 ⇒ 服务端再回 402 ⇒ 又弹一次")
    }

    func testTypedPasswordAlsoCarriesTheOTP() {
        let picked = NASCredentialPick.pick(typedPassword: "typed",
                                            storedPassword: nil,
                                            otp: "654321")
        XCTAssertEqual(picked?.otp, "654321")
    }

    func testBothPathsCarryTheOTPIdentically() {
        let typed = NASCredentialPick.pick(typedPassword: "typed", storedPassword: nil, otp: "111111")
        let stored = NASCredentialPick.pick(typedPassword: "", storedPassword: "stored", otp: "111111")
        XCTAssertEqual(typed?.otp, stored?.otp, "两条路对动态码的处理必须一致")
    }

    func testEmptyOTPIsTreatedAsNoOTP() {
        let picked = NASCredentialPick.pick(typedPassword: "typed",
                                            storedPassword: nil,
                                            otp: "")
        XCTAssertNil(picked?.otp, "空串动态码等于没码")
    }
}


final class NASCredentialSaveTests: XCTestCase {

    func testSessionSecretWinsOverTypedPassword() {
        XCTAssertEqual(NASCredentialSave.pick(sessionSecret: "refresh-token",
                                              typedPassword: "typed"),
                       "refresh-token")
    }

    func testPasswordBrandsKeepSavingTheTypedPassword() {
        XCTAssertEqual(NASCredentialSave.pick(sessionSecret: nil, typedPassword: "typed"),
                       "typed", "账密品牌的保存行为不许被这次改动波及")
    }

    func testEmptySessionSecretFallsThroughToPassword() {
        XCTAssertEqual(NASCredentialSave.pick(sessionSecret: "", typedPassword: "typed"),
                       "typed")
        XCTAssertEqual(NASCredentialSave.pick(sessionSecret: "   ", typedPassword: "typed"),
                       "typed", "纯空白也不算一串凭据")
    }

    func testNothingToSaveMeansNilNotAnEmptyString() {
        XCTAssertNil(NASCredentialSave.pick(sessionSecret: nil, typedPassword: ""))
        XCTAssertNil(NASCredentialSave.pick(sessionSecret: "", typedPassword: ""))
    }
}
