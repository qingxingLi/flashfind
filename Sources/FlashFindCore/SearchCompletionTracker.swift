import Foundation

public struct SearchCompletionTracker {

    public let requested: Set<String>
    private var terminated: Set<String> = []

    public init(requested: Set<String>) { self.requested = requested }

    /// 本次实际会派发给 Provider 的来源集合。
    /// 打字阶段（includeRemote == false）NAS 不会发请求，就不能算进"还在搜"的等待集合。
    public static func dispatchedSources(
        planned: Set<String>,
        remoteSourceIDs: Set<String>,
        includeLocal: Bool,
        includeRemote: Bool,
        remoteSearchesWhileTyping: Bool = SearchCoordinator.remoteSearchesWhileTyping
    ) -> Set<String> {
        var result = planned
        if !includeLocal { result.formIntersection(remoteSourceIDs) }
        if !(includeRemote || remoteSearchesWhileTyping) { result.subtract(remoteSourceIDs) }
        return result
    }

    public mutating func note(_ event: ProviderEvent) {
        guard event.isTerminal else { return }
        terminated.insert(event.sourceID)
    }

    public var isSearching: Bool { !requested.isSubset(of: terminated) }

    public var pendingSources: Set<String> { requested.subtracting(terminated) }
}
