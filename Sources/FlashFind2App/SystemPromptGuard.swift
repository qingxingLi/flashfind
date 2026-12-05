import Foundation
import FlashFindCore

@MainActor
final class SystemPromptGuard {
    @MainActor static let shared = SystemPromptGuard()

    /// 嵌套计数，避免多处钥匙串交互/保存互相踩掉宽限窗。
    private var depth = 0
    private var endedAt: Date?

    var blocksDismissal: Bool {
        SystemPromptFocusPolicy.blocksDismissal(
            promptInFlight: depth > 0,
            secondsSincePromptEnded: endedAt.map { Date().timeIntervalSince($0) })
    }

    func begin() {
        depth += 1
        endedAt = nil
    }

    func end() {
        guard depth > 0 else { return }
        depth -= 1
        if depth == 0 { endedAt = Date() }
    }

    /// 外部系统弹窗（如本地网络授权）每次点击都续期宽限窗。
    func noteExternalPrompt() {
        endedAt = Date()
    }

    func around<T>(_ body: () -> T) -> T {
        begin()
        defer { end() }
        return body()
    }
}
