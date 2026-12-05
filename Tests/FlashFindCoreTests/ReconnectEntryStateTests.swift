import XCTest
@testable import FlashFindCore

final class ReconnectEntryStateTests: XCTestCase {

    func testUsesStoredCredentialWhenItActuallyExists() {
        XCTAssertEqual(ReconnectEntryState.route(rememberPassword: true, hasStoredCredential: true),
                       .storedCredential)
        XCTAssertTrue(ReconnectEntryState.canReconnectSilently(rememberPassword: true,
                                                              hasStoredCredential: true))
    }

    func testAsksForPasswordWhenRememberedButNothingStored() {
        guard case .askForPassword(let reason) = ReconnectEntryState.route(rememberPassword: true,
                                                                          hasStoredCredential: false)
        else { return XCTFail("勾了记住却没有密码时，不能走静默重连") }
        XCTAssertEqual(reason, ReconnectEntryState.missingStoredReason)
        XCTAssertTrue(reason.contains("没存上"))
        XCTAssertTrue(reason.contains("清除"), "两种可能都要说，不能编一个确定的原因：\(reason)")
        XCTAssertTrue(reason.contains("记住"), "要说清怎样以后不用再输：\(reason)")
    }

    func testAsksForPasswordWhenRememberWasTurnedOff() {
        guard case .askForPassword(let reason) = ReconnectEntryState.route(rememberPassword: false,
                                                                          hasStoredCredential: true)
        else { return XCTFail("没勾记住时不该宣称能用已保存的密码") }
        XCTAssertEqual(reason, ReconnectEntryState.notRememberedReason)
        XCTAssertTrue(reason.contains("没有勾选"), "要如实说是用户的选择：\(reason)")
        XCTAssertTrue(reason.contains("勾上之后"), "要给出下一步：\(reason)")
    }

    func testRememberFlagAloneIsNotEnough() {
        XCTAssertFalse(ReconnectEntryState.canReconnectSilently(rememberPassword: true,
                                                               hasStoredCredential: false),
                       "配置里勾了记住 ≠ 本机真有密码")
    }
}

final class NASRowActionTests: XCTestCase {

    func testShowsDisconnectWhenReadyAndNotMarkedOffline() {
        XCTAssertEqual(NASRowAction.decide(ready: true, markedOffline: false), .disconnect)
    }

    func testShowsReconnectImmediatelyAfterDisconnectMarked() {
        XCTAssertEqual(NASRowAction.decide(ready: true, markedOffline: true), .reconnect,
                       "断开意图已确立，按钮不许等异步收尾才切换")
    }

    func testShowsReconnectWhenNotReady() {
        XCTAssertEqual(NASRowAction.decide(ready: false, markedOffline: false), .reconnect)
        XCTAssertEqual(NASRowAction.decide(ready: false, markedOffline: true), .reconnect)
    }
}
