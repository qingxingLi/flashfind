import Foundation
import CoreGraphics

public enum LinkedWindowFollower {

    public enum Moved: String, Sendable, Equatable {
        case field
        case results
    }

    public static func relativeOffset(field: CGPoint, results: CGPoint) -> CGVector {
        CGVector(dx: results.x - field.x, dy: results.y - field.y)
    }

    public static func shouldFollow(pointerDown: Bool,
                                    resultsVisible: Bool,
                                    isProgrammaticPlacement: Bool,
                                    isSyncing: Bool) -> Bool {
        pointerDown && resultsVisible && !isProgrammaticPlacement && !isSyncing
    }

    public static func alignedOrigin(moving: Moved,
                                     moverOrigin: CGPoint,
                                     offset: CGVector) -> CGPoint {
        switch moving {
        case .field:
            return CGPoint(x: moverOrigin.x + offset.dx, y: moverOrigin.y + offset.dy)
        case .results:
            return CGPoint(x: moverOrigin.x - offset.dx, y: moverOrigin.y - offset.dy)
        }
    }

    public static func shouldDeferAutoLayout(pointerDown: Bool, isSyncing: Bool) -> Bool {
        pointerDown || isSyncing
    }
}
