import XCTest
@testable import FlashFindCore

final class TourPinnedClosePolicyTests: XCTestCase {
    func testOnlyTheTourPinnedWindowIsClosed() {
        let tourPinned = UUID()
        let userPinned1 = UUID()
        let userPinned2 = UUID()

        let targets = TourPinnedClosePolicy.targets(
            tourPinnedID: tourPinned,
            openIDs: [userPinned1, tourPinned, userPinned2])

        XCTAssertEqual(targets, [tourPinned],
                       "★ 只关导览造的那块；用户自己钉住的几批必须原样留着")
    }

    func testNothingClosedWhenTourHasNoPinnedWindow() {
        XCTAssertEqual(TourPinnedClosePolicy.targets(tourPinnedID: nil, openIDs: [UUID()]), [])
    }

    func testNothingClosedWhenTourPinnedWindowIsAlreadyGone() {
        XCTAssertEqual(TourPinnedClosePolicy.targets(tourPinnedID: UUID(), openIDs: [UUID()]), [])
    }
}
