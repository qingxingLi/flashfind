import Foundation

public enum NASSourceHealth: String, Sendable {
    case unconfigured, connecting, ready, offline, needsAttention
    public var title: String {
        switch self {
        case .unconfigured: return "未配置"
        case .connecting: return "正在连接"
        case .ready: return "正常"
        case .offline: return "离线"
        case .needsAttention: return "需要处理"
        }
    }
    public var symbol: String {
        switch self {
        case .unconfigured: return "circle.dashed"
        case .connecting: return "arrow.triangle.2.circlepath"
        case .ready: return "checkmark.circle.fill"
        case .offline: return "wifi.slash"
        case .needsAttention: return "exclamationmark.circle.fill"
        }
    }
}

public struct NASSourceStatus: Sendable {
    public var health: NASSourceHealth = .unconfigured
    public var message = ""
    public var availableShares: [String] = []
    public var selectedScope = ""
    public var discoveredPort: Int?
    public var searching = false
    public var requiredAction: NASSourceRequiredAction?
    public var needsOTP: Bool = false
    public var otpRejected: Bool = false
    public init() {}
}

public enum ReconnectRoute: Equatable {
    case storedCredential
    case askForPassword(reason: String)
}

public enum ReconnectEntryState {

    public static func route(rememberPassword: Bool, hasStoredCredential: Bool) -> ReconnectRoute {
        if rememberPassword && hasStoredCredential { return .storedCredential }
        if !rememberPassword { return .askForPassword(reason: notRememberedReason) }
        return .askForPassword(reason: missingStoredReason)
    }

    public static let notRememberedReason =
        "这台 NAS 没有勾选「记住这台 NAS 的密码」，需要输入一次。"
        + "勾上之后，断开再重连就不用再输了。"

    public static let missingStoredReason =
        "本机凭据文件里没有这台 NAS 的密码（可能上次没存上，或刚被清除）。"
        + "请在这里输入一次；连接成功且勾了「记住密码」，以后重连会直接连上。"

    public static func canReconnectSilently(rememberPassword: Bool, hasStoredCredential: Bool) -> Bool {
        route(rememberPassword: rememberPassword, hasStoredCredential: hasStoredCredential) == .storedCredential
    }
}

public enum NASRowAction: Equatable {
    case disconnect
    case reconnect

    public static func decide(ready: Bool, markedOffline: Bool) -> NASRowAction {
        if ready && !markedOffline { return .disconnect }
        return .reconnect
    }
}
