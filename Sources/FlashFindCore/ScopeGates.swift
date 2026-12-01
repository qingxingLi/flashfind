import Foundation

/// 「有在途工作在跑，等它落定再决定」的闸门。
///
/// 为什么单独抽出来：`NASSearchProvider` 里**改搜索范围**与**取消/返回收尾**
/// 两块几乎同构（计数 + 序号 + 等待者数组），却内联在一个 1300 行的
/// @MainActor 类里。而这里唯一会崩的地方是 `CheckedContinuation` 被 resume
/// 两次——抽成小类型才可能被单测直接锁住（`ScopeGateTests`）。
///
/// 只在 MainActor 上使用：Provider 本身是 @MainActor，闸门跟着它，
/// 所以内部不需要加锁。
@MainActor
public final class ScopeMutationGate {
    /// 在途请求计数。>0 表示用户的一次改范围还没落定。
    private var depth = 0
    /// 单调递增序号。收尾方拿它当「我之后有没有人又发起」的凭证。
    public private(set) var sequence = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    public var isPending: Bool { depth > 0 }
    public var waiterCount: Int { waiters.count }

    /// 认领一次在途请求，返回递增后的序号（= 这一次请求的凭证）。
    @discardableResult
    public func begin() -> Int {
        sequence += 1
        depth += 1
        return sequence
    }

    /// 落定一次在途请求；归零时唤醒全部等待者。
    public func end() {
        depth = max(0, depth - 1)
        guard depth == 0 else { return }
        let pending = waiters
        guard !pending.isEmpty else { return }
        waiters.removeAll()
        for waiter in pending { waiter.resume() }
    }

    /// 等到没有在途请求。请求自身有超时，这里不另设时限。
    public func drain() async {
        guard depth > 0 else { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            waiters.append(continuation)
        }
    }
}

/// 「取消 / 返回 / 切换来源」的收尾闸门：布尔 + 等待者，没有计数。
///
/// 与 `ScopeMutationGate` 的差别是**语义**不是实现：收尾是「一次借用」，
/// 重复 `begin()` 不该累加——累加之后一次 `end()` 唤不醒等待者，
/// 界面就卡在「正在收尾」，而这是原实现刻意用 `teardownPending = true`
/// （覆盖赋值而不是自增）表达的东西。
@MainActor
public final class TeardownGate {
    public private(set) var isPending = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    public var hasWaiters: Bool { !waiters.isEmpty }

    /// 认领收尾。重复认领幂等（见类型注释）。
    public func begin() { isPending = true }

    /// 收尾落定（成功回滚、如实失败、让位都算）。
    public func end() {
        isPending = false
        let pending = waiters
        guard !pending.isEmpty else { return }
        waiters.removeAll()
        for waiter in pending { waiter.resume() }
    }

    /// 等收尾真正完成后再借用会话，不另设短时限。
    public func drain() async {
        guard isPending else { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            waiters.append(continuation)
        }
    }
}
