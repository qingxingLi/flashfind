import CoreServices
import Foundation

public struct AppSearchCandidate: Sendable, Equatable {

    public let name: String

    public let url: URL

    public let aliases: [String]

    public init(name: String, url: URL) {
        self.init(name: name, url: url, aliases: [])
    }

    public init(name: String, url: URL, aliases: [String]) {
        self.name = name
        self.url = url
        self.aliases = aliases
    }

    public var matchKeys: [String] {
        var keys = [name]
        for alias in aliases where !alias.isEmpty && !keys.contains(alias) {
            keys.append(alias)
        }
        return keys
    }
}

public enum AppCatalog {

    public static let defaultDirectories: [URL] = [
        URL(fileURLWithPath: "/Applications"),
        URL(fileURLWithPath: "/Applications/Utilities"),
        URL(fileURLWithPath: "/System/Applications"),
        URL(fileURLWithPath: "/System/Applications/Utilities"),
        URL(fileURLWithPath: "/System/Library/CoreServices/Applications"),
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications"),
    ]

    public static func scan(directories: [URL] = defaultDirectories,
                            displayName: (URL) -> String? = { spotlightDisplayName(url: $0) })
        -> [AppSearchCandidate] {
        let manager = FileManager.default
        var found: [AppSearchCandidate] = []
        var seen = Set<String>()
        for directory in directories {
            guard let entries = try? manager.contentsOfDirectory(atPath: directory.path) else { continue }
            for entry in entries where entry.hasSuffix(".app") {
                let url = directory.appendingPathComponent(entry)

                guard seen.insert(entry).inserted else { continue }
                let stem = String(entry.dropLast(".app".count))
                guard !stem.isEmpty else { continue }
                let localized = displayName(url)
                found.append(AppSearchCandidate(name: localized ?? stem,
                                                url: url,

                                                aliases: localized == nil ? [] : [stem]))
            }
        }
        return found
    }

    public static func spotlightDisplayName(url: URL) -> String? {
        guard let item = MDItemCreateWithURL(nil, url as CFURL),
              let raw = MDItemCopyAttribute(item, kMDItemDisplayName) as? String else { return nil }
        return normalizeDisplayName(raw)
    }

    static func normalizeDisplayName(_ raw: String?) -> String? {
        guard let raw else { return nil }

        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmed.hasSuffix(".app") ? String(trimmed.dropLast(".app".count)) : trimmed
        return name.isEmpty ? nil : name
    }

    static func rank(name: String, query: String) -> Int {
        let foldedName = fold(name)
        let foldedQuery = fold(query)
        if foldedName == foldedQuery { return 0 }
        if foldedName.hasPrefix(foldedQuery) { return 1 }
        return foldedName.contains(foldedQuery) ? 2 : 3
    }

    public static func rank(for candidate: AppSearchCandidate, query: String) -> Int? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var best: Int?
        for key in candidate.matchKeys {
            let grade = SearchMatch.evaluate(name: key, query: trimmed).grade
            guard grade != .none else { continue }

            let value = grade.legacyRank == 4 ? 3 : grade.legacyRank
            if best.map({ value < $0 }) ?? true { best = value }
        }
        return best
    }

    public static func matches(_ candidates: [AppSearchCandidate], query: String,
                               limit: Int = 20) -> [AppSearchCandidate] {
        guard limit > 0 else { return [] }
        var hits: [(candidate: AppSearchCandidate, rank: Int)] = []
        for candidate in candidates {
            guard let value = rank(for: candidate, query: query) else { continue }
            hits.append((candidate, value))
        }
        hits.sort { a, b in
            a.rank != b.rank ? a.rank < b.rank
                : a.candidate.name.count != b.candidate.name.count ? a.candidate.name.count < b.candidate.name.count
                : a.candidate.name < b.candidate.name
        }
        return Array(hits.prefix(limit).map(\.candidate))
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive],
                     locale: Locale(identifier: "en_US_POSIX"))
    }
}
