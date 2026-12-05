import XCTest
@testable import FlashFindCore

@MainActor
final class ScopeGateTests: XCTestCase {

    private func waitUntil(_ condition: @escaping () -> Bool, _ label: String = #function) async {
        for _ in 0..<10_000 where !condition() {
            await Task.yield()
        }
        XCTAssertTrue(condition(), "\(label)：条件在 10000 次让步内没有成立")
    }

    func testDrainReturnsImmediatelyWhenIdle() async {
        let gate = ScopeMutationGate()
        await gate.drain()
        XCTAssertFalse(gate.isPending)
        XCTAssertEqual(gate.waiterCount, 0)
    }

    func testBeginIncrementsSequenceAndDepth() {
        let gate = ScopeMutationGate()
        XCTAssertEqual(gate.begin(), 1)
        XCTAssertEqual(gate.begin(), 2)
        XCTAssertTrue(gate.isPending)
        gate.end()
        XCTAssertTrue(gate.isPending, "还有一层在途")
        gate.end()
        XCTAssertFalse(gate.isPending)
    }

    func testDrainWaitsForTheLastEnd() async {
        let gate = ScopeMutationGate()
        gate.begin()
        gate.begin()
        var released = false
        let waiter = Task { @MainActor in
            await gate.drain()
            released = true
        }
        await waitUntil({ gate.waiterCount == 1 })
        gate.end()
        await Task.yield()
        XCTAssertFalse(released, "还剩一层在途，不能放行")
        gate.end()
        await waiter.value
        XCTAssertTrue(released)
        XCTAssertEqual(gate.waiterCount, 0)
    }

    func testEndWithoutBeginIsHarmless() {
        let gate = ScopeMutationGate()
        gate.end()
        gate.end()
        XCTAssertFalse(gate.isPending)
        XCTAssertEqual(gate.sequence, 0)
    }

    func testTicketSeesNewerMutation() {
        let gate = ScopeMutationGate()
        gate.begin()
        let ticket = gate.sequence
        XCTAssertFalse(gate.sequence > ticket)
        gate.begin()
        XCTAssertTrue(gate.sequence > ticket)
    }

    func testTeardownDrainReturnsImmediatelyWhenIdle() async {
        let gate = TeardownGate()
        await gate.drain()
        XCTAssertFalse(gate.isPending)
    }

    func testTeardownBeginIsIdempotent() async {
        let gate = TeardownGate()
        gate.begin()
        gate.begin()
        var released = false
        let waiter = Task { @MainActor in
            await gate.drain()
            released = true
        }
        await waitUntil({ gate.hasWaiters })
        gate.end()
        await waiter.value
        XCTAssertTrue(released)
        XCTAssertFalse(gate.isPending)
    }

    func testSecondEndDoesNotResumeAgain() async {
        let gate = TeardownGate()
        gate.begin()
        let waiter = Task { @MainActor in await gate.drain() }
        await waitUntil({ gate.hasWaiters })
        gate.end()
        gate.end()
        await waiter.value
        XCTAssertFalse(gate.isPending)
    }
}
