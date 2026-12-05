import Foundation

public struct CredentialVault: Equatable, Sendable {

    public static let itemAccount = "vault"

    public static let currentVersion = 1

    public enum Decoded: Equatable, Sendable {
        case empty
        case ok(CredentialVault)
        case damaged(CredentialStoreProblem)
    }

    public private(set) var entries: [String: String]

    public init(entries: [String: String] = [:]) {
        self.entries = entries.filter { !$0.key.isEmpty }
    }

    public var isEmpty: Bool { entries.isEmpty }

    public var accounts: [String] { entries.keys.sorted() }

    public func value(for account: String) -> String? {
        guard let value = entries[account], !value.isEmpty else { return nil }
        return value
    }

    public mutating func set(_ value: String, for account: String) {
        guard !account.isEmpty else { return }
        guard !value.isEmpty else {
            entries.removeValue(forKey: account)
            return
        }
        entries[account] = value
    }

    public mutating func remove(_ account: String) {
        entries.removeValue(forKey: account)
    }


    public func encoded() -> String {
        let body = accounts.map { account in
            "\"\(Self.escape(account))\":\"\(Self.escape(entries[account] ?? ""))\""
        }.joined(separator: ",")
        return "{\"v\":\(Self.currentVersion),\"entries\":{\(body)}}"
    }

    public static func decode(_ json: String?) -> Decoded {
        guard let json, !json.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .empty
        }
        guard let data = json.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .damaged(.undecodable)
        }
        if let version = root["v"] as? Int, version > currentVersion {
            return .damaged(.newerVersion(version))
        }
        guard let raw = root["entries"] as? [String: Any] else {
            return .damaged(.undecodable)
        }
        var entries: [String: String] = [:]
        for (key, value) in raw {
            guard let text = value as? String else { return .damaged(.undecodable) }
            if !key.isEmpty, !text.isEmpty { entries[key] = text }
        }
        return .ok(CredentialVault(entries: entries))
    }

    private static func escape(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.count + 8)
        for character in text.unicodeScalars {
            switch character {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if character.value < 0x20 {
                    out += String(format: "\\u%04x", character.value)
                } else {
                    out.unicodeScalars.append(character)
                }
            }
        }
        return out
    }
}
