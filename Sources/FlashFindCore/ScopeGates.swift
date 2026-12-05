import Foundation

@MainActor
public final class ScopeMutationGate {
    private var depth = 0
    public private(set) var sequence = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    public var isPending: Bool { depth > 0 }
    public var waiterCount: Int { waiters.count }

    @discardableResult
    public func begin() -> Int {
        sequence += 1
        depth += 1
        return sequence
    }

    public func end() {
        depth = max(0, depth - 1)
        guard depth == 0 else { return }
        let pending = waiters
        guard !pending.isEmpty else { return }
        waiters.removeAll()
        for waiter in pending { waiter.resume() }
    }

    public func drain() async {
        guard depth > 0 else { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            waiters.append(continuation)
        }
    }
}

@MainActor
public final class TeardownGate {
    public private(set) var isPending = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    public var hasWaiters: Bool { !waiters.isEmpty }

    public func begin() { isPending = true }

    public func end() {
        isPending = false
        let pending = waiters
        guard !pending.isEmpty else { return }
        waiters.removeAll()
        for waiter in pending { waiter.resume() }
    }

    public func drain() async {
        guard isPending else { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            waiters.append(continuation)
        }
    }
}
