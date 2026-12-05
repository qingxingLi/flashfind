import Foundation

public enum EndpointProbe {
    public static let candidatePorts = [5001, 5000, 5003, 5005, 443]

    public struct Candidate: Sendable {
        public let port: Int
        public let endpoint: String
        public let hasFileStation: Bool
    }

    public static func host(of input: String) -> String? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        for scheme in ["https://", "http://"] where text.lowercased().hasPrefix(scheme) {
            text = String(text.dropFirst(scheme.count)); break
        }
        if let slash = text.firstIndex(of: "/") { text = String(text[..<slash]) }
        if let at = text.lastIndex(of: "@") { text = String(text[text.index(after: at)...]) }
        if let colon = text.lastIndex(of: ":"), text[text.index(after: colon)...].allSatisfy({ $0.isNumber }) {
            text = String(text[..<colon])
        }
        guard !text.isEmpty, text.count <= 253, !text.contains("..") else { return nil }
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-")
        guard text.allSatisfy({ allowed.contains($0) }) else { return nil }
        let labels = text.split(separator: ".", omittingEmptySubsequences: false)
        guard text.first != ".", text.last != "." else { return nil }
        for label in labels {
            guard !label.isEmpty,
                  let first = label.first, let last = label.last,
                  first != "-", last != "-",
                  label.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }) else { return nil }
        }
        return text
    }

    public static func firstWorking(
        host: String,
        ports: [Int] = candidatePorts,
        timeout: TimeInterval = 3,
        check: (Int) async -> Candidate?
    ) async -> Candidate? {
        for port in ports {
            if let candidate = await check(port) { return candidate }
        }
        return nil
    }

    public static func parseAPIInfo(_ data: Data?) -> Bool {
        guard let data, let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let payload = root["data"] as? [String: Any] else { return false }
        return payload["SYNO.API.Auth"] != nil && payload["SYNO.FileStation.Info"] != nil
    }
}
