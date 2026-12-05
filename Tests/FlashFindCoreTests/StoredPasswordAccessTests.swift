import XCTest
@testable import FlashFindCore

final class StoredPasswordAccessTests: XCTestCase {

    func testReadsStoredPasswordWhenAllThreeConditionsHold() {
        XCTAssertTrue(StoredPasswordAccess.shouldReadStoredPassword(
            typedPasswordIsEmpty: true, rememberPassword: true, identityChanged: false))
    }

    func testDoesNotReadWhenTypedPasswordPresent() {
        XCTAssertFalse(StoredPasswordAccess.shouldReadStoredPassword(
            typedPasswordIsEmpty: false, rememberPassword: true, identityChanged: false))
    }

    func testDoesNotReadWhenRememberPasswordOff() {
        XCTAssertFalse(StoredPasswordAccess.shouldReadStoredPassword(
            typedPasswordIsEmpty: true, rememberPassword: false, identityChanged: false))
    }

    func testDoesNotReadWhenIdentityChanged() {
        XCTAssertFalse(StoredPasswordAccess.shouldReadStoredPassword(
            typedPasswordIsEmpty: true, rememberPassword: true, identityChanged: true))
    }

    func testCanRequestWhenRememberOnAndIdentityUnchanged() {
        XCTAssertTrue(StoredPasswordAccess.canRequestStoredPassword(
            rememberPassword: true, identityChanged: false))
    }

    func testCannotRequestWhenRememberOffOrIdentityChanged() {
        XCTAssertFalse(StoredPasswordAccess.canRequestStoredPassword(
            rememberPassword: false, identityChanged: false),
            "没勾记住密码")
        XCTAssertFalse(StoredPasswordAccess.canRequestStoredPassword(
            rememberPassword: true, identityChanged: true),
            "地址或账号变过，旧密码不再属于这个目标")
    }
}
