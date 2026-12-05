import Foundation

public enum ConnectionDiagnostics {
    public struct Line: Equatable, Sendable {
        public let title: String
        public let value: String
        public let ok: Bool
        public init(title: String, value: String, ok: Bool) {
            self.title = title; self.value = value; self.ok = ok
        }
    }

    public static func summary(config: NASSourceConfig,
                              status: NASSourceStatus,
                              ready: Bool,
                              evidence: DeviceReachability.Evidence = .unknown) -> [Line] {
        var lines: [Line] = []

        lines.append(Line(title: "参与搜索", value: config.enabled ? "已开启" : "已关闭", ok: config.enabled))

        let display = DeviceReachability.display(ready: ready, evidence: evidence)
        let connection: String
        let connectionOK: Bool
        switch display {
        case .connected:
            connection = "正常"; connectionOK = true
        case .deviceOffline:
            connection = DeviceReachability.offlineDiagnostic; connectionOK = false
        case .notConnected:
            connection = status.health == .connecting ? "正在连接" : "未连接"
            connectionOK = false
        }
        lines.append(Line(title: "连接", value: connection, ok: connectionOK))

        if config.scopes.isEmpty {
            lines.append(Line(title: "搜索位置", value: "未选择", ok: false))
        } else {
            let names = config.scopes.map(NASSourceRowModel.scopeDisplayName).joined(separator: "、")
            lines.append(Line(title: "搜索位置", value: names, ok: true))
        }

        let usable = display == .connected && !config.scopes.isEmpty && config.enabled
        lines.append(Line(title: "搜索", value: usable ? "可用" : "不可用", ok: usable))

        if !status.message.isEmpty {
            lines.append(Line(title: "说明", value: status.message, ok: status.health == .ready))
        }
        return lines
    }
}
