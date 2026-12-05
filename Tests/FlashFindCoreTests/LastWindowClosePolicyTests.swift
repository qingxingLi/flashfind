import XCTest
@testable import FlashFindCore

final class LastWindowClosePolicyTests: XCTestCase {

    func testRestoresTheSearchPanelWhenNoOtherWindowIsVisible() {
        XCTAssertTrue(LastWindowClosePolicy.shouldRestoreSearchPanel(hasOtherVisibleWindow: false))
    }

    func testDoesNotStealFocusWhenAnotherWindowIsStillOpen() {
        XCTAssertFalse(LastWindowClosePolicy.shouldRestoreSearchPanel(hasOtherVisibleWindow: true))
    }

    func testAutomaticTerminationIsDisabledWithANonEmptyReason() {
        let reason = LastWindowClosePolicy.automaticTerminationDisabledReason
        XCTAssertFalse(reason.isEmpty, "禁用自动终止必须留下可检索的理由")
        XCTAssertTrue(reason.contains("闪寻"), "理由要能归属到本应用：\(reason)")
    }
}
