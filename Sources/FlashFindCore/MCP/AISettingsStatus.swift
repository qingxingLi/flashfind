import Foundation

public enum MCPHelperStatus: Equatable, Sendable {

    case running

    case notStarted

    case ownedByAnotherInstance

    case failed(String)

    public init(start: AuthorityListener.StartResult?) {
        switch start {
        case .listening: self = .running
        case .ownedByAnotherInstance: self = .ownedByAnotherInstance
        case .failed(let reason): self = .failed(reason)
        case nil: self = .notStarted
        }
    }

    public var title: String {
        switch self {
        case .running: return "正常运行"
        case .notStarted: return "未启动"
        case .ownedByAnotherInstance: return "被另一份闪寻占用"
        case .failed: return "启动失败"
        }
    }

    public var detail: String {
        switch self {
        case .running:
            return "闪寻正在等待 AI 客户端连接。客户端由你在 Claude、Codex 这类工具里自行启动。"
        case .notStarted:
            return "本次启动还没有开始监听，AI 现在连不上闪寻。"
        case .ownedByAnotherInstance:
            return "这个服务由另一份闪寻提供。同一台 Mac 上只运行一份，设置里的授权才对得上。"
        case .failed(let reason):
            return "监听没有起来：\(reason)"
        }
    }

    public var isHealthy: Bool { self == .running }
}

public struct AIHistorySummary: Equatable, Sendable {

    public let isRecording: Bool

    public let eventCount: Int?

    public init(isRecording: Bool, eventCount: Int?) {
        self.isRecording = isRecording
        self.eventCount = eventCount
    }

    public var isUnavailable: Bool { eventCount == nil }

    public var title: String {
        guard !isUnavailable else { return "不可用" }
        return isRecording ? "已开启" : "已关闭"
    }

    public var detail: String {
        guard let count = eventCount else {
            return "历史库打不开，AI 查不到以前看过哪些文件（recent 只会返回空）。"
        }
        if isRecording {
            return "AI 每次成功找到文件都会记一条，目前 \(count) 条。"
        }
        return "AI 访问关着，不再记录；已有的 \(count) 条仍保留。"
    }

    public var canClear: Bool { (eventCount ?? 0) > 0 }
}

public enum AIHistoryClearOutcome: Equatable, Sendable {
    case cleared(Int)
    case unavailable
    case failed
}

public enum AIHistoryText {

    public static let clearButton = "清空历史…"

    public static let clearTitle = "清空 AI 历史？"
    public static let clearDetail = "这会删掉全部访问记录，清空后不可恢复。AI 已经拿到的文件编号仍然有效，不影响它继续查同一个文件。"

    public static func cleared(_ count: Int) -> String {
        "已清空 \(count) 条历史。"
    }

    public static let clearFailed = "清空没有成功，历史库现在写不进去。"
    public static let clearUnavailable = "历史库不可用，没有可清空的记录。"
}
