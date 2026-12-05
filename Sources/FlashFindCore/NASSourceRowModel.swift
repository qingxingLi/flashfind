import Foundation

public enum NASSourceRequiredAction: String, Sendable {

    case retry

    case login

    case continueSetup

    public var buttonTitle: String {
        switch self {
        case .retry: return "重试"
        case .login: return "登录"
        case .continueSetup: return "继续设置"
        }
    }
}

public struct NASSourceRowModel: Equatable, Sendable {
    public let title: String

    public let detail: String

    public let locations: String

    public let action: NASSourceRequiredAction?

    public let enabled: Bool

    public let health: NASSourceHealth

    public init(title: String, detail: String, locations: String,
                action: NASSourceRequiredAction?, enabled: Bool, health: NASSourceHealth) {
        self.title = title
        self.detail = detail
        self.locations = locations
        self.action = action
        self.enabled = enabled
        self.health = health
    }

    public static func scopeDisplayName(_ scope: String) -> String {
        NASScopeLabel.text(for: scope)
    }

    public static func make(config: NASSourceConfig, status: NASSourceStatus, ready: Bool,
                            evidence: DeviceReachability.Evidence = .unknown) -> NASSourceRowModel {
        let title = config.displayName
        let locations = config.scopes.map(scopeDisplayName).joined(separator: "、")

        if !config.enabled {
            return NASSourceRowModel(title: title, detail: "已关闭", locations: locations,
                                     action: nil, enabled: false, health: .unconfigured)
        }

        if DeviceReachability.display(ready: ready, evidence: evidence) == .deviceOffline {
            return NASSourceRowModel(title: title,
                                     detail: config.vendor.shortTitle + " · " + DeviceReachability.offlineDetail,
                                     locations: locations, action: .retry, enabled: true,
                                     health: .offline)
        }

        if !config.isConnectConfigured {
            return NASSourceRowModel(title: title, detail: "需要填写地址与账号", locations: locations,
                                     action: .continueSetup, enabled: true, health: .unconfigured)
        }

        if ready {
            if config.scopes.isEmpty {

                return NASSourceRowModel(title: title, detail: "需要选择搜索位置", locations: "",
                                         action: .continueSetup, enabled: true, health: .needsAttention)
            }
            return NASSourceRowModel(title: title, detail: config.vendor.shortTitle + " · 已连接",
                                     locations: locations, action: nil, enabled: true, health: .ready)
        }

        if let required = status.requiredAction {
            return NASSourceRowModel(title: title,
                                     detail: shortDetail(required, config: config, needsOTP: status.needsOTP),
                                     locations: locations, action: required, enabled: true,
                                     health: status.health == .unconfigured ? .offline : status.health)
        }

        if status.health == .connecting {
            return NASSourceRowModel(title: title, detail: "正在连接…", locations: locations,
                                     action: nil, enabled: true, health: .connecting)
        }

        return NASSourceRowModel(title: title, detail: "未连接", locations: locations,
                                 action: .retry, enabled: true, health: .offline)
    }

    static func shortDetail(_ action: NASSourceRequiredAction,
                            config: NASSourceConfig,
                            needsOTP: Bool = false) -> String {
        switch action {
        case .retry:
            return "无法连接"
        case .login:
            return needsOTP ? "需要输入动态码" : "需要重新登录"
        case .continueSetup:
            return config.scopes.isEmpty ? "需要选择搜索位置" : "需要继续设置"
        }
    }
}
