import Foundation

public struct SearchRequestInputs: Sendable {

    public let includeLocal: Bool
    public let includeApps: Bool
    public let includeNAS: Bool
    public let nasCandidates: [(sourceID: String, ready: Bool, enabled: Bool)]
    public let authorizedRoots: [String: [String]]
    public let target: SearchTarget

    public init(includeLocal: Bool, includeApps: Bool, includeNAS: Bool,
                nasCandidates: [(sourceID: String, ready: Bool, enabled: Bool)],
                authorizedRoots: [String: [String]], target: SearchTarget) {
        self.includeLocal = includeLocal
        self.includeApps = includeApps
        self.includeNAS = includeNAS
        self.nasCandidates = nasCandidates
        self.authorizedRoots = authorizedRoots
        self.target = target
    }

    public var isNarrowed: Bool { target != .unrestricted }

    public var isCompleteForTarget: Bool {
        switch target {
        case .unrestricted, .local:
            return true
        case .sourceRoot(let sourceID, let root):
            guard let candidate = nasCandidates.first(where: { $0.sourceID == sourceID }),
                  candidate.ready, candidate.enabled else { return false }
            return authorizedRoots[sourceID]?.contains(root) == true
        }
    }

    public static func assemble(localEnabled: Bool, masterEnabled: Bool,
                                scopeIncludesLocal: Bool, scopeIncludesNAS: Bool,
                                providers: [(id: String, ready: Bool)],
                                configs: [(id: String, sourceID: String, enabled: Bool, scopes: [String])],
                                target: SearchTarget) -> SearchRequestInputs {
        SearchRequestInputs(
            includeLocal: localEnabled && scopeIncludesLocal,
            includeApps: localEnabled && scopeIncludesLocal,
            includeNAS: masterEnabled && scopeIncludesNAS,
            nasCandidates: providers.map { provider in
                (sourceID: provider.id,
                 ready: provider.ready,
                 enabled: configs.first(where: { $0.id == provider.id })?.enabled == true)
            },
            authorizedRoots: configs.reduce(into: [String: [String]]()) { map, config in
                map[config.sourceID] = config.scopes
            },
            target: target)
    }
}
