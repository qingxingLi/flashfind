import Foundation

public enum PermissionDenial: String, Equatable, Sendable {
    case mcpDisabled = "mcp_disabled"
    case sourceDenied = "source_denied"
}

public enum PermissionDecision: Equatable, Sendable {
    case allow(sources: [String], warnings: [String])
    case deny(code: PermissionDenial, message: String)

    public var allowedSources: [String] {
        if case .allow(let sources, _) = self { return sources }
        return []
    }
}

public enum PermissionPolicy {


    static let switchOffMessage = "AI access is turned off in FlashFind settings. Turn it on and choose at least one source."
    static let nothingAuthorizedMessage = "No source is currently authorized for AI access. Choose at least one source in FlashFind settings."
    static let nothingRequestedMessage = "No source was requested."
    static let nothingUsableMessage = "None of the requested sources is available for AI access."

    public static func decision(mcpEnabled: Bool,
                                allowedSources: Set<String>,
                                requested: [String]?,
                                existing: Set<String>) -> PermissionDecision {
        guard mcpEnabled else { return .deny(code: .mcpDisabled, message: switchOffMessage) }

        let usable = allowedSources.intersection(existing)
        guard !usable.isEmpty else { return .deny(code: .mcpDisabled, message: nothingAuthorizedMessage) }

        guard let requested else {
            return .allow(sources: usable.sorted(), warnings: [])
        }
        guard !requested.isEmpty else { return .deny(code: .sourceDenied, message: nothingRequestedMessage) }

        var seen = Set<String>()
        var granted: [String] = []
        var warnings: [String] = []
        for id in requested where seen.insert(id).inserted {
            if usable.contains(id) {
                granted.append(id)
            } else {
                warnings.append("source_denied:\(id)")
            }
        }
        guard !granted.isEmpty else { return .deny(code: .sourceDenied, message: nothingUsableMessage) }
        return .allow(sources: granted.sorted(), warnings: warnings)
    }
}
