import Foundation

public struct SearchRootLimit: Hashable, Sendable {
    public let sourceID: String
    public let roots: [String]

    public init(sourceID: String, roots: [String]) {
        self.sourceID = sourceID
        self.roots = roots
    }
}

public struct SearchRequestPlan {

    public let sourceIDs: Set<String>

    public let rootLimit: SearchRootLimit?

    public init(localSourceID: String,
                appSourceID: String,
                includeLocal: Bool,
                includeApps: Bool,
                includeNAS: Bool,
                nasCandidates: [(sourceID: String, ready: Bool, enabled: Bool)],
                target: SearchTarget = .unrestricted,
                authorizedRoots: [String: [String]] = [:]) {
        var ids = Set<String>()
        var limit: SearchRootLimit?

        switch target {
        case .unrestricted:
            if includeLocal { ids.insert(localSourceID) }
            if includeApps { ids.insert(appSourceID) }
            if includeNAS {
                for candidate in nasCandidates where candidate.ready && candidate.enabled {
                    ids.insert(candidate.sourceID)
                }
            }
        case .local:
            if includeLocal {
                ids.insert(localSourceID)
                if includeApps { ids.insert(appSourceID) }
            }
        case .sourceRoot(let sourceID, let root):
            guard includeNAS else { break }
            guard let candidate = nasCandidates.first(where: { $0.sourceID == sourceID }),
                  candidate.ready, candidate.enabled else { break }
            let granted = authorizedRoots[sourceID] ?? []
            guard granted.contains(root) else { break }
            ids.insert(sourceID)
            limit = SearchRootLimit(sourceID: sourceID, roots: [root])
        }

        sourceIDs = ids
        rootLimit = limit
    }

    public var isEmpty: Bool { sourceIDs.isEmpty }
}
