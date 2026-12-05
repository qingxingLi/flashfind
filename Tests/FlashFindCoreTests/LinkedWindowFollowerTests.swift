import XCTest
import Foundation
import CoreGraphics
@testable import FlashFindCore

final class LinkedWindowFollowerTests: XCTestCase {

    private let field = CGPoint(x: 400, y: 700)
    private let results = CGPoint(x: 400, y: 220)

    func testRelativeOffsetIsObservedNotAssumed() {
        let delta = LinkedWindowFollower.relativeOffset(field: field, results: results)
        XCTAssertEqual(delta.dx, 0, accuracy: 0.0001)
        XCTAssertEqual(delta.dy, -480, accuracy: 0.0001)
    }

    func testDraggingTheFieldMovesTheResultsByTheSameDelta() {
        let offset = LinkedWindowFollower.relativeOffset(field: field, results: results)
        let movedField = CGPoint(x: field.x + 120, y: field.y - 35)
        let companion = LinkedWindowFollower.alignedOrigin(moving: .field,
                                                           moverOrigin: movedField,
                                                           offset: offset)
        XCTAssertEqual(companion.x, results.x + 120, accuracy: 0.0001)
        XCTAssertEqual(companion.y, results.y - 35, accuracy: 0.0001)
        XCTAssertEqual(LinkedWindowFollower.relativeOffset(field: movedField, results: companion).dy,
                       offset.dy,
                       accuracy: 0.0001)
    }

    func testDraggingTheResultsMovesTheFieldByTheSameDelta() {
        let offset = LinkedWindowFollower.relativeOffset(field: field, results: results)
        let movedResults = CGPoint(x: results.x - 90, y: results.y + 60)
        let companion = LinkedWindowFollower.alignedOrigin(moving: .results,
                                                           moverOrigin: movedResults,
                                                           offset: offset)
        XCTAssertEqual(companion.x, field.x - 90, accuracy: 0.0001)
        XCTAssertEqual(companion.y, field.y + 60, accuracy: 0.0001)
    }

    func testClampedResultsKeepTheirObservedOffset() {
        let clampedResults = CGPoint(x: 400, y: 12)
        let offset = LinkedWindowFollower.relativeOffset(field: field, results: clampedResults)
        let movedField = CGPoint(x: field.x + 50, y: field.y - 200)
        let companion = LinkedWindowFollower.alignedOrigin(moving: .field,
                                                           moverOrigin: movedField,
                                                           offset: offset)
        XCTAssertEqual(companion.x, 450, accuracy: 0.0001)
        XCTAssertEqual(companion.y, -188, accuracy: 0.0001)
        XCTAssertEqual(LinkedWindowFollower.relativeOffset(field: movedField, results: companion).dy,
                       offset.dy,
                       accuracy: 0.0001)
    }

    func testZeroDeltaLeavesTheCompanionAlone() {
        let offset = LinkedWindowFollower.relativeOffset(field: field, results: results)
        let companion = LinkedWindowFollower.alignedOrigin(moving: .field,
                                                           moverOrigin: field,
                                                           offset: offset)
        XCTAssertEqual(companion.x, results.x, accuracy: 0.0001)
        XCTAssertEqual(companion.y, results.y, accuracy: 0.0001)
    }

    func testOnlyARealPointerDragStartsFollowing() {
        XCTAssertTrue(LinkedWindowFollower.shouldFollow(pointerDown: true, resultsVisible: true,
                                                        isProgrammaticPlacement: false, isSyncing: false))
        XCTAssertFalse(LinkedWindowFollower.shouldFollow(pointerDown: false, resultsVisible: true,
                                                         isProgrammaticPlacement: false, isSyncing: false))
        XCTAssertFalse(LinkedWindowFollower.shouldFollow(pointerDown: true, resultsVisible: false,
                                                         isProgrammaticPlacement: false, isSyncing: false))
    }

    func testProgrammaticPlacementDoesNotStartFollowing() {
        XCTAssertFalse(LinkedWindowFollower.shouldFollow(pointerDown: true, resultsVisible: true,
                                                         isProgrammaticPlacement: true, isSyncing: false))
    }

    func testSyncingDoesNotStartAReverseFollow() {
        XCTAssertFalse(LinkedWindowFollower.shouldFollow(pointerDown: true, resultsVisible: true,
                                                         isProgrammaticPlacement: false, isSyncing: true))
    }

    func testAutoLayoutIsDeferredWhileDraggingOrSyncing() {
        XCTAssertTrue(LinkedWindowFollower.shouldDeferAutoLayout(pointerDown: true, isSyncing: false))
        XCTAssertTrue(LinkedWindowFollower.shouldDeferAutoLayout(pointerDown: false, isSyncing: true))
        XCTAssertTrue(LinkedWindowFollower.shouldDeferAutoLayout(pointerDown: true, isSyncing: true))
        XCTAssertFalse(LinkedWindowFollower.shouldDeferAutoLayout(pointerDown: false, isSyncing: false))
    }

    func testAlignedOriginUsesTheObservedOffset() {
        let offset = LinkedWindowFollower.relativeOffset(field: field, results: results)
        let fieldAfter = CGPoint(x: 520, y: 665)
        let companion = LinkedWindowFollower.alignedOrigin(moving: .field,
                                                           moverOrigin: fieldAfter,
                                                           offset: offset)
        XCTAssertEqual(companion.x, 520, accuracy: 0.0001)
        XCTAssertEqual(companion.y, 185, accuracy: 0.0001)
    }

    func testAlignedOriginReversesTheOffsetForTheResults() {
        let offset = LinkedWindowFollower.relativeOffset(field: field, results: results)
        let resultsAfter = CGPoint(x: 310, y: 280)
        let companion = LinkedWindowFollower.alignedOrigin(moving: .results,
                                                           moverOrigin: resultsAfter,
                                                           offset: offset)
        XCTAssertEqual(companion.x, 310, accuracy: 0.0001)
        XCTAssertEqual(companion.y, 760, accuracy: 0.0001)
    }

    func testAlignedOriginRecoversAfterAMissedFrame() {
        let offset = LinkedWindowFollower.relativeOffset(field: field, results: results)
        let fieldAfterTwoFrames = CGPoint(x: 400 + 37, y: 700 - 11)
        let companion = LinkedWindowFollower.alignedOrigin(moving: .field,
                                                           moverOrigin: fieldAfterTwoFrames,
                                                           offset: offset)
        let still = LinkedWindowFollower.relativeOffset(field: fieldAfterTwoFrames, results: companion)
        XCTAssertEqual(still.dx, offset.dx, accuracy: 0.0001)
        XCTAssertEqual(still.dy, offset.dy, accuracy: 0.0001)
    }
}
