import XCTest
@testable import FlashFindCore

/// `ScopeMutationGate` / `TeardownGate` 的行为锁定。
///
/// 为什么值得单测：这两个闸门里唯一会**直接崩溃**（而不是报错）的地方，是
/// `CheckedContinuation` 被 resume 两次；而它们守的是「改搜索范围」与
/// 「取消/返回收尾」的先后顺序——顺序错了在界面上表现为「卡片卡在正在收尾」
/// 或「迟到的旧回滚覆盖了新保存」，都只在真机偶发。
///
/// 判据一律落在闸门自己的可观察量（`waiterCount` / `isPending` / `sequence`）上，
/// 不 sleep 赌调度：等待者先在 `waiterCount` 上挂住，再由测试确定地 `end()`。
@MainActor
final class ScopeGateTests: XCTestCase {

    /// 忙等（只让出执行权）直到条件成立；上限只是防拼错导致挂死。
    private func waitUntil(_ condition: @escaping () -> Bool, _ label: String = #function) async {
        for _ in 0..<10_000 where !condition() {
            await Task.yield()
        }
        XCTAssertTrue(condition(), "\(label)：条件在 10000 次让步内没有成立")
    }

    // MARK: - ScopeMutationGate

    func testDrainReturnsImmediatelyWhenIdle() async {
        let gate = ScopeMutationGate()
        await gate.drain()          // 没有在途请求时必须立即返回，不能挂住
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

    /// 收到的是**最后一次** end：中间那次不能放行等待者。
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

    /// end 多于 begin 不崩、也不把深度压成负数。
    func testEndWithoutBeginIsHarmless() {
        let gate = ScopeMutationGate()
        gate.end()
        gate.end()
        XCTAssertFalse(gate.isPending)
        XCTAssertEqual(gate.sequence, 0)
    }

    /// 收尾凭证：认领之后又有人发起，`hasScopeMutationNewer` 必须看得见。
    func testTicketSeesNewerMutation() {
        let gate = ScopeMutationGate()
        gate.begin()
        let ticket = gate.sequence
        XCTAssertFalse(gate.sequence > ticket)
        gate.begin()
        XCTAssertTrue(gate.sequence > ticket)
    }

    // MARK: - TeardownGate

    func testTeardownDrainReturnsImmediatelyWhenIdle() async {
        let gate = TeardownGate()
        await gate.drain()
        XCTAssertFalse(gate.isPending)
    }

    /// 收尾是「一次借用」：重复 begin 幂等，一次 end 就要放行所有等待者。
    /// 若这里退化成计数，一次 end 唤不醒等待者 → 界面卡在「正在收尾」。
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

    /// 一次 end 只能唤醒一次：多调一次 end 不能重复 resume（否则直接崩）。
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
