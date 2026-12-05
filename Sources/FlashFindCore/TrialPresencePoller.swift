import Foundation

/// 试用包进程存在性的周期轮询。
///
/// macOS 27 不对 `LSUIElement` 应用投递 `NSWorkspace` 的 launch/terminate 通知，
/// 因此让键/恢复不能只挂在通知上。这里按固定间隔主动采样，只有采样值真正变化时
/// 才回调，避免无谓地反复刷新快捷键。
public final class TrialPresencePoller {
    public typealias Sample = () -> Bool
    public typealias Schedule = (_ interval: TimeInterval, _ work: @escaping () -> Void) -> Void

    public static let defaultInterval: TimeInterval = 1.0

    private let interval: TimeInterval
    private let sample: Sample
    private let schedule: Schedule
    private var lastKnown: Bool?
    private var polling = false

    /// 采样值真正发生变化时回调（启动时的首次采样也算一次）。
    public var onChange: ((Bool) -> Void)?

    public init(interval: TimeInterval = TrialPresencePoller.defaultInterval,
                sample: @escaping Sample,
                schedule: @escaping Schedule,
                onChange: ((Bool) -> Void)? = nil) {
        self.interval = interval
        self.sample = sample
        self.schedule = schedule
        self.onChange = onChange
    }

    /// 启动轮询：立即采样一次（启动让键依赖这次首采样），随后每隔 `interval` 复查。
    public func start() {
        guard !polling else { return }
        polling = true
        refresh()
        scheduleNext()
    }

    /// 停止轮询；已排程但尚未执行的回调会自行丢弃。
    public func stop() {
        polling = false
    }

    /// 主动采样一次；值未变化时不触发回调。
    public func refresh() {
        let running = sample()
        guard running != lastKnown else { return }
        lastKnown = running
        onChange?(running)
    }

    private func scheduleNext() {
        schedule(interval) { [weak self] in
            guard let self, self.polling else { return }
            self.refresh()
            self.scheduleNext()
        }
    }
}
