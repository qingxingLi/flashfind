import XCTest
import Foundation
import CoreGraphics
@testable import FlashFindCore

final class WindowGroupPolicyTests: XCTestCase {

    func testAttachOnlyWhenResultsAreVisibleAndNotYetAttached() {
        XCTAssertTrue(WindowGroupPolicy.shouldAttach(resultsVisible: true, isAttached: false))
        XCTAssertFalse(WindowGroupPolicy.shouldAttach(resultsVisible: true, isAttached: true))
        XCTAssertFalse(WindowGroupPolicy.shouldAttach(resultsVisible: false, isAttached: false))
        XCTAssertFalse(WindowGroupPolicy.shouldAttach(resultsVisible: false, isAttached: true))
    }

    func testDetachOnlyWhenHiddenAndAttached() {
        XCTAssertTrue(WindowGroupPolicy.shouldDetach(resultsVisible: false, isAttached: true))
        XCTAssertFalse(WindowGroupPolicy.shouldDetach(resultsVisible: true, isAttached: true))
        XCTAssertFalse(WindowGroupPolicy.shouldDetach(resultsVisible: false, isAttached: false))
    }

    func testExpectedChildOriginKeepsTheObservedOffset() {
        let parentBefore = CGPoint(x: 320, y: 700)
        let childBefore = CGPoint(x: 320, y: 210)
        let parentAfter = CGPoint(x: 401, y: 664)
        let expected = WindowGroupPolicy.expectedChildOrigin(parentBefore: parentBefore,
                                                              parentAfter: parentAfter,
                                                              childBefore: childBefore)
        XCTAssertEqual(expected.x, 401, accuracy: 0.0001)
        XCTAssertEqual(expected.y, 174, accuracy: 0.0001)
        let before = CGVector(dx: childBefore.x - parentBefore.x, dy: childBefore.y - parentBefore.y)
        let after = CGVector(dx: expected.x - parentAfter.x, dy: expected.y - parentAfter.y)
        XCTAssertEqual(before.dx, after.dx, accuracy: 0.0001)
        XCTAssertEqual(before.dy, after.dy, accuracy: 0.0001)
    }

    func testExpectedChildOriginSurvivesMissedFrames() {
        let before = CGPoint(x: 100, y: 500)
        let child = CGPoint(x: 100, y: 100)
        let one = WindowGroupPolicy.expectedChildOrigin(parentBefore: before,
                                                         parentAfter: CGPoint(x: 110, y: 495),
                                                         childBefore: child)
        let two = WindowGroupPolicy.expectedChildOrigin(parentBefore: before,
                                                         parentAfter: CGPoint(x: 130, y: 480),
                                                         childBefore: child)
        XCTAssertEqual(two.y - one.y, -15, accuracy: 0.0001)
        XCTAssertEqual(two.x - one.x, 20, accuracy: 0.0001)
    }

    func testAttachedGroupNeverFallsBackToDidMoveChasing() {
        XCTAssertFalse(WindowGroupPolicy.shouldFollowByNotification(isAttached: true))
        XCTAssertTrue(WindowGroupPolicy.shouldFollowByNotification(isAttached: false))
    }

    func testAutoLayoutIsDeferredOnlyWhilePointerIsDown() {
        XCTAssertTrue(WindowGroupPolicy.shouldDeferAutoLayout(pointerDown: true))
        XCTAssertFalse(WindowGroupPolicy.shouldDeferAutoLayout(pointerDown: false))
    }

    func testOnlyPinnedSnapshotMayBeDraggedIndependently() {
        XCTAssertFalse(WindowGroupPolicy.mayDragResultsWindowIndependently(isPinnedSnapshot: false),
                       "★ 未固定的结果窗不许自己被拖走，只能跟搜索框整体移动")
        XCTAssertTrue(WindowGroupPolicy.mayDragResultsWindowIndependently(isPinnedSnapshot: true),
                      "★ 钉住后的快照窗是独立窗口，必须仍能按住背景任意拖")
    }

    func testDragPermissionDoesNotDependOnAttachmentState() {
        for attached in [true, false] {
            _ = attached
            XCTAssertFalse(WindowGroupPolicy.mayDragResultsWindowIndependently(isPinnedSnapshot: false))
        }
        XCTAssertTrue(WindowGroupPolicy.mayDragResultsWindowIndependently(isPinnedSnapshot: true))
    }
}
