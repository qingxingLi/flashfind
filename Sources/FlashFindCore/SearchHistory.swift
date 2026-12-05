import Foundation

public struct SearchHistory: Equatable, Sendable {
    public static let storageKey = "ff2.searchHistory.v1"
    public static let limit = 20
    static let maxQueryLength = 120

    public private(set) var queries: [String]

    public init(queries: [String] = []) {
        var seen = Set<String>()
        var cleaned: [String] = []
        for raw in queries {
            guard let query = Self.normalize(raw),
                  seen.insert(query.lowercased()).inserted else { continue }
            cleaned.append(query)
            if cleaned.count == Self.limit { break }
        }
        self.queries = cleaned
    }

    public var isEmpty: Bool { queries.isEmpty }

    public func recording(_ raw: String) -> SearchHistory {
        guard let query = Self.normalize(raw) else { return self }
        var next = queries.filter { $0.lowercased() != query.lowercased() }
        next.insert(query, at: 0)
        return SearchHistory(queries: Array(next.prefix(Self.limit)))
    }

    public func removing(_ query: String) -> SearchHistory {
        SearchHistory(queries: queries.filter { $0.lowercased() != query.lowercased() })
    }

    public func cleared() -> SearchHistory { SearchHistory() }

    static func normalize(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return String(trimmed.prefix(maxQueryLength))
    }

    public static func load(from preferences: any ClientPreferences) -> SearchHistory {
        SearchHistory(queries: preferences.stringArray(forKey: storageKey) ?? [])
    }

    public func save(to preferences: any ClientPreferences) {
        preferences.set(queries, forKey: Self.storageKey)
    }
}

public enum ContentSearchPreference {
    public static let storageKey = "ff2.contentSearch.v1"
    public static let defaultValue = false

    public static func resolve(stored: Any?) -> Bool {
        stored as? Bool ?? defaultValue
    }

    public static func load(from preferences: any ClientPreferences) -> Bool {
        resolve(stored: preferences.object(forKey: storageKey))
    }
}
