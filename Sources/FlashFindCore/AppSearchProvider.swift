import Foundation

@MainActor
public final class AppSearchProvider: SearchProvider {
    public let source = SearchSource.apps

    public var limit: Int

    public var cacheLifetime: TimeInterval

    private let scan: @Sendable () -> [AppSearchCandidate]
    private var cached: [AppSearchCandidate]?
    private var cachedAt: Date?

    public init(limit: Int = 20, cacheLifetime: TimeInterval = 30,
                scan: @escaping @Sendable () -> [AppSearchCandidate] = { AppCatalog.scan() }) {
        self.limit = limit
        self.cacheLifetime = cacheLifetime
        self.scan = scan
    }

    public func cancel(queryID: UUID) {}

    private func candidates() -> [AppSearchCandidate] {
        if let cached, let cachedAt, Date().timeIntervalSince(cachedAt) < cacheLifetime {
            return cached
        }
        let fresh = scan()
        cached = fresh
        cachedAt = Date()
        return fresh
    }

    public func search(_ text: String, queryID: UUID, emit: @escaping @MainActor (ProviderEvent) -> Void) async {
        emit(ProviderEvent(queryID: queryID, sourceID: source.id, state: .searching))
        let parsed = SearchQueryParser.parse(text)
        guard !parsed.hasFormatFilter, !parsed.keywords.isEmpty else {
            emit(ProviderEvent(queryID: queryID, sourceID: source.id, results: [],
                               state: .completed, reportedTotal: 0))
            return
        }
        let hits = AppCatalog.matches(candidates(), query: parsed.keywords, limit: limit)
        emit(ProviderEvent(queryID: queryID, sourceID: source.id,
                           results: hits.map { candidate in
                               SearchResult(id: "app:" + candidate.url.path,
                                            name: candidate.name,
                                            relativePath: candidate.url.path,
                                            sourceID: source.id,
                                            sourceName: source.displayName,
                                            kind: "app",
                                            size: nil,
                                            localURL: candidate.url,
                                            rank: AppCatalog.rank(for: candidate, query: parsed.keywords) ?? 2)
                           },
                           state: .completed,
                           reportedTotal: hits.count))
    }
}
