import Foundation

public struct WebOrigin: Equatable, Sendable {
    public let scheme: String
    public let host: String
    public let port: Int

    public init?(scheme: String, host: String, port: Int) {
        let normalizedScheme = scheme.lowercased()
        guard normalizedScheme == "https" || normalizedScheme == "http" else { return nil }
        let normalizedHost = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalizedHost.isEmpty else { return nil }
        let effective = port > 0 ? port : Self.defaultPort(for: normalizedScheme)
        guard (1...65535).contains(effective) else { return nil }
        self.scheme = normalizedScheme
        self.host = normalizedHost
        self.port = effective
    }

    public static func defaultPort(for scheme: String) -> Int {
        scheme.lowercased() == "https" ? 443 : 80
    }

    public func admits(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == self.scheme,
              let host = url.host, host.lowercased() == self.host else { return false }
        return (url.port ?? Self.defaultPort(for: scheme)) == port
    }
}
