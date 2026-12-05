import Foundation

public struct HistoryContext: Equatable, Sendable {

    public static let maxLabelLength = 256

    public static let unknownAgent = "unknown"

    public let sessionID: String

    public let agentID: String

    public init(sessionID: String, agentID: String) {
        self.sessionID = sessionID
        self.agentID = agentID
    }

    public var clamped: HistoryContext {
        HistoryContext(sessionID: Self.normalize(sessionID),
                       agentID: Self.normalize(agentID))
    }

    static func agentLabel(name: String?, version: String?, launchedAt: Date) -> String {
        let cleanName = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanVersion = version?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !cleanName.isEmpty else {
            return "\(Self.unknownAgent)/\(Int(launchedAt.timeIntervalSince1970))"
        }
        return cleanVersion.isEmpty ? cleanName : "\(cleanName)/\(cleanVersion)"
    }

    static func normalize(_ raw: String) -> String {
        var flattened = ""
        for scalar in raw.unicodeScalars {

            flattened.append(CharacterSet.controlCharacters.contains(scalar) ? " " : Character(scalar))
        }

        let words = flattened.split(whereSeparator: { $0 == " " || $0.isNewline })
        return words.isEmpty ? Self.unknownAgent : String(words.joined(separator: " ").prefix(maxLabelLength))
    }
}

public final class HistoryContextSource: Sendable {

    private let launchedAt: Date

    private let labels = LockedBox<(name: String?, version: String?)>((nil, nil))

    public let sessionID: String

    public init(sessionID: String = UUID().uuidString, launchedAt: Date = Date()) {
        self.sessionID = sessionID
        self.launchedAt = launchedAt
    }

    public func noteClient(name: String?, version: String?) {
        labels.snapshot = (name, version)
    }

    public func current() -> HistoryContext {
        let (name, version) = labels.snapshot
        return HistoryContext(sessionID: sessionID,
                              agentID: HistoryContext.agentLabel(name: name,
                                                                 version: version,
                                                                 launchedAt: launchedAt))
            .clamped
    }
}

extension HistoryContext: Codable {

    private enum CodingKeys: String, CodingKey {
        case sessionID = "session_id"
        case agentID = "agent_id"
    }
}
