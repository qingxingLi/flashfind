import Foundation

public enum ClientCapabilitySanitizer {

    public static func sanitize(_ raw: Data) -> Data {
        guard let root = try? JSONSerialization.jsonObject(with: raw),
              var object = root as? [String: Any],
              object["method"] as? String == "initialize",
              var params = object["params"] as? [String: Any],
              var capabilities = params["capabilities"] as? [String: Any],
              let experimental = capabilities["experimental"]
        else { return raw }

        if let map = experimental as? [String: Any] {
            let kept = map.filter { $0.value is String }
            if kept.count == map.count { return raw }
            if kept.isEmpty {
                capabilities.removeValue(forKey: "experimental")
            } else {
                capabilities["experimental"] = kept
            }
        } else {
            capabilities.removeValue(forKey: "experimental")
        }

        params["capabilities"] = capabilities
        object["params"] = params

        guard let rewritten = try? JSONSerialization.data(withJSONObject: object,
                                                          options: [.sortedKeys])
        else { return raw }

        if raw.last == UInt8(ascii: "\n") {
            return rewritten + Data([UInt8(ascii: "\n")])
        }
        return rewritten
    }
}
