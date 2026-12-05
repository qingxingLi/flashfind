import Foundation
import CoreGraphics

public enum WindowGroupPolicy {

    public static func mayDragResultsWindowIndependently(isPinnedSnapshot: Bool) -> Bool {
        isPinnedSnapshot
    }

    public static func shouldAttach(resultsVisible: Bool, isAttached: Bool) -> Bool {
        resultsVisible && !isAttached
    }

    public static func shouldDetach(resultsVisible: Bool, isAttached: Bool) -> Bool {
        !resultsVisible && isAttached
    }

    public static func expectedChildOrigin(parentBefore: CGPoint,
                                            parentAfter: CGPoint,
                                            childBefore: CGPoint) -> CGPoint {
        CGPoint(x: childBefore.x + parentAfter.x - parentBefore.x,
                y: childBefore.y + parentAfter.y - parentBefore.y)
    }

    public static func shouldFollowByNotification(isAttached: Bool) -> Bool {
        !isAttached
    }

    public static func shouldDeferAutoLayout(pointerDown: Bool) -> Bool {
        pointerDown
    }
}
