import Foundation

public struct SearchCompletionTracker {

    public let requested: Set<String>
    private var terminated: Set<String> = []

    public init(requested: Set<String>) { self.requested = requested }

    public static func dispatchedSources(
        planned: Set<String>,
        remoteSourceIDs: Set<String>,
        includeLocal: Bool,
        includeRemote: Bool,
        queryAcceptedForNAS: Bool = true,
        remoteSearchesWhileTyping: Bool = SearchCoordinator.remoteSearchesWhileTyping
    ) -> Set<String> {
        var result = planned
        if !includeLocal { result.formIntersection(remoteSourceIDs) }
        if !(includeRemote || remoteSearchesWhileTyping) || !queryAcceptedForNAS {
            result.subtract(remoteSourceIDs)
        }
        return result
    }

    public mutating func note(_ event: ProviderEvent) {
        guard event.isTerminal else { return }
        terminated.insert(event.sourceID)
    }

    public var isSearching: Bool { !requested.isSubset(of: terminated) }

    public var pendingSources: Set<String> { requested.subtracting(terminated) }
}
