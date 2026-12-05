import CryptoKit
import Foundation

public struct CredentialIdentity: Sendable, Equatable, Hashable {

    public var host: String
    public var port: Int
    public var username: String

    public init(host: String, port: Int, username: String) {
        self.host = host
        self.port = port
        self.username = username
    }

    private var canonical: String {
        let host = self.host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let user = username.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return "\(host)\u{1F}\(port)\u{1F}\(user)"
    }

    public var fingerprint: String {
        let digest = SHA256.hash(data: Data(canonical.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

public enum CredentialEnvelope {

    private static let version = 1

    public static func wrap(_ secret: String, identity: CredentialIdentity) -> String {
        let object: [String: Any] = ["v": version, "fp": identity.fingerprint, "secret": secret]
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let text = String(data: data, encoding: .utf8) else {
            return "{\"v\":\(version),\"fp\":\"\(identity.fingerprint)\",\"secret\":\"\"}"
        }
        return text
    }

    public static func unwrap(_ raw: String, identity: CredentialIdentity) -> String? {
        guard let data = raw.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let version = object["v"] as? Int, version == Self.version,
              let fingerprint = object["fp"] as? String,
              fingerprint == identity.fingerprint,
              let secret = object["secret"] as? String, !secret.isEmpty else { return nil }
        return secret
    }
}
