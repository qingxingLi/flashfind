import Foundation

@MainActor
public final class SourceConnectIntent {

    public struct Token: Equatable, Sendable {
        public let sourceID: String
        public let epoch: UInt64

        public let fingerprint: String
        public init(sourceID: String, epoch: UInt64, fingerprint: String) {
            self.sourceID = sourceID; self.epoch = epoch; self.fingerprint = fingerprint
        }
    }

    private var epochs: [String: UInt64] = [:]

    public init() {}

    @discardableResult
    public func begin(_ config: NASSourceConfig) -> Token {
        let next = (epochs[config.sourceID] ?? 0) &+ 1
        epochs[config.sourceID] = next
        return Token(sourceID: config.sourceID, epoch: next, fingerprint: Self.fingerprint(config))
    }

    @discardableResult
    public func invalidate(_ sourceID: String) -> UInt64 {
        let next = (epochs[sourceID] ?? 0) &+ 1
        epochs[sourceID] = next
        return next
    }

    public func isCurrent(_ token: Token, config: NASSourceConfig?) -> Bool {
        guard epochs[token.sourceID] == token.epoch else { return false }
        guard let config else { return true }
        return Self.fingerprint(config) == token.fingerprint
    }

    public func isCurrent(_ token: Token) -> Bool { isCurrent(token, config: nil) }

    public static func fingerprint(_ config: NASSourceConfig) -> String {
        [config.hostName,
         String(config.effectivePort),
         config.username,
         config.vendor.rawValue,
         config.usesPlainHTTP ? "http" : "https"].joined(separator: "|")
    }
}
