import XCTest
@testable import FlashFindCore

final class AuthorizationSessionResumeTests: XCTestCase {

    private func resume(hasCode: Bool = true,
                        pending: (host: String, port: Int)? = ("192.0.2.96", 5001),
                        host: String = "192.0.2.96", port: Int = 5001) -> Bool {
        AuthorizationSessionResume.shouldResume(hasAuthorizeCode: hasCode,
                                                pendingEndpoint: pending,
                                                host: host, port: port)
    }

    func testResumesWhenCodeAndEndpointMatch() {
        XCTAssertTrue(resume())
    }

    func testDoesNotResumeWithoutAuthorizeCode() {
        XCTAssertFalse(resume(hasCode: false))
    }

    func testDoesNotResumeWhenHostChanged() {
        XCTAssertFalse(resume(host: "192.0.2.97"))
    }

    func testDoesNotResumeWhenPortChanged() {
        XCTAssertFalse(resume(port: 5000))
    }

    func testDoesNotResumeWithoutPendingEndpoint() {
        XCTAssertFalse(resume(pending: nil))
    }
}
