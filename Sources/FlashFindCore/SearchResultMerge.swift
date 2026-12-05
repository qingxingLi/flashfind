import Foundation

public enum SearchResultMerge {

    public static func precedes(_ a: SearchResult, _ b: SearchResult) -> Bool {
        if a.score != b.score { return a.score > b.score }
        if a.rank != b.rank { return a.rank < b.rank }
        if a.name != b.name { return a.name < b.name }
        return a.id < b.id
    }

    public static func apply(existing: [SearchResult], incoming: [SearchResult]) -> [SearchResult] {
        guard !incoming.isEmpty else { return existing }
        var merged = existing
        var index = [String: Int](minimumCapacity: existing.count)
        for (offset, row) in existing.enumerated() where index[row.id] == nil {
            index[row.id] = offset
        }
        var needsSort = false
        for row in incoming {
            if let offset = index[row.id] {
                let previous = merged[offset]
                guard previous != row else { continue }
                if previous.rank != row.rank || previous.name != row.name
                    || previous.score != row.score { needsSort = true }
                merged[offset] = row
            } else {
                index[row.id] = merged.count
                merged.append(row)
                needsSort = true
            }
        }
        if needsSort { merged.sort(by: precedes) }
        return merged
    }
}
