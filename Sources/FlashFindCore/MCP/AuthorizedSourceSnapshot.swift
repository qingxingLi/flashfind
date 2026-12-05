import Foundation

public struct AuthorizedSourceSnapshot: Equatable, Sendable {

    public let ids: [String]

    public let warnings: [String]

    private let names: [String: String]

    private let handles: [String: SourceExecutionHandle]

    public init(scope: AuthorizationScope, registry: [AuthoritySource]) {

        var byID: [String: AuthoritySource] = [:]
        for source in registry where byID[source.id] == nil {
            byID[source.id] = source
        }

        var seen = Set<String>()
        var kept: [String] = []
        for id in scope.sourceIDs where seen.insert(id).inserted {
            kept.append(id)
        }
        kept.sort()

        self.ids = kept
        self.warnings = scope.warnings
        self.names = kept.reduce(into: [:]) { result, id in
            if let name = byID[id]?.name { result[id] = name }
        }
        self.handles = kept.reduce(into: [:]) { result, id in
            if let handle = byID[id]?.execution { result[id] = handle }
        }
    }

    public var count: Int { ids.count }
    public var isEmpty: Bool { ids.isEmpty }

    public static func == (lhs: AuthorizedSourceSnapshot, rhs: AuthorizedSourceSnapshot) -> Bool {
        lhs.ids == rhs.ids && lhs.warnings == rhs.warnings && lhs.names == rhs.names
    }

    public func contains(_ id: String) -> Bool { ids.contains(id) }

    public func execution(for id: String) -> SourceExecutionHandle? { handles[id] }

    public func hasProvider(for id: String) -> Bool {
        guard ids.contains(id) else { return false }
        return handles[id] != nil
    }

    public var namedSources: [AuthoritySource] {
        ids.compactMap { id in names[id].map { AuthoritySource(id: id, name: $0) } }
    }
}
