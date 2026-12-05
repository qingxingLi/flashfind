import Foundation

public enum DeviceReachability {

    public enum Evidence: String, Sendable, Equatable {

        case responded

        case unreachable

        case unknown
    }

    public enum Display: String, Sendable, Equatable {

        case connected

        case deviceOffline

        case notConnected
    }

    public static let offlineDetail = "设备不可达"

    public static let offlineDiagnostic = "设备不可达"

    public static let probeCooldown: TimeInterval = Limits.deviceProbeCooldown

    public static func display(ready: Bool, evidence: Evidence) -> Display {
        guard ready else { return .notConnected }
        if evidence == .unreachable { return .deviceOffline }
        return .connected
    }

    public static func evidence(statusCode: Int?, transportErrorCode: Int?) -> Evidence {
        if let code = transportErrorCode {
            switch code {
            case -1009, -1005: return .unknown
            case -999: return .unknown
            default: return .unreachable
            }
        }
        guard let status = statusCode else { return .unknown }
        if (500...599).contains(status) { return .unknown }
        if (100...499).contains(status) { return .responded }
        return .unknown
    }

    public static func shouldProbe(ready: Bool,
                                   enabled: Bool,
                                   isConnectConfigured: Bool,
                                   lastProbeAt: Date?,
                                   now: Date,
                                   cooldown: TimeInterval = probeCooldown) -> Bool {
        guard ready, enabled, isConnectConfigured else { return false }
        guard let last = lastProbeAt else { return true }
        return now.timeIntervalSince(last) >= cooldown
    }

    public static func probeURL(scheme: String, host: String, port: Int,
                                basePath: String, isSynology: Bool) -> URL? {
        guard !host.isEmpty, port > 0 else { return nil }
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.port = port
        if isSynology {
            components.path = "/webapi/query.cgi"
            components.queryItems = [
                URLQueryItem(name: "api", value: "SYNO.API.Info"),
                URLQueryItem(name: "version", value: "1"),
                URLQueryItem(name: "method", value: "query"),
                URLQueryItem(name: "query", value: "SYNO.API.Auth")
            ]
        } else {
            let path = basePath.trimmingCharacters(in: .whitespacesAndNewlines)
            components.path = path.isEmpty ? "/" : path
        }
        return components.url
    }
}
