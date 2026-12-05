import Foundation

public enum SearchResultLimit {

    public static let perSearch = 200

    public static let step = perSearch

    public static func caption(totalMatched: Int, shown: Int) -> String? {
        guard totalMatched > shown, shown > 0 else { return nil }
        return "共 \(totalMatched) 条匹配，已按匹配度与修改日期排好，先显示前 \(shown) 条"
    }

    public static let continueTitle = "继续搜索"

    public static func continueHelp(remaining: Int) -> String {
        remaining > 0 ? "再显示 \(min(remaining, step)) 条（还有 \(remaining) 条没显示）" : continueTitle
    }
}

public struct SearchResultWindow: Equatable {

    public private(set) var all: [SearchResult] = []

    public private(set) var totalMatched = 0

    public private(set) var limit: Int
    private let initialLimit: Int
    private var seen: Set<String> = []

    public init(limit: Int = SearchResultLimit.perSearch) {
        let value = max(0, limit)
        self.initialLimit = value
        self.limit = value
    }

    public var rows: [SearchResult] { Array(all.prefix(limit)) }

    public var canShowMore: Bool { all.count > limit }

    public var hiddenCount: Int { max(0, all.count - limit) }

    public var isTruncated: Bool { totalMatched > rows.count }

    public var caption: String? {
        SearchResultLimit.caption(totalMatched: totalMatched, shown: rows.count)
    }

    public mutating func integrate(_ incoming: [SearchResult]) {
        guard !incoming.isEmpty else { return }
        for row in incoming where seen.insert(row.id).inserted { totalMatched += 1 }
        all = SearchResultMerge.apply(existing: all, incoming: incoming)
    }

    @discardableResult
    public mutating func showMore(step: Int = SearchResultLimit.step) -> Bool {
        guard canShowMore, step > 0 else { return false }
        limit = min(all.count, limit + step)
        return true
    }

    public mutating func reset() {
        all = []
        totalMatched = 0
        limit = initialLimit
        seen.removeAll(keepingCapacity: false)
    }

    public static func fixture(_ rows: [SearchResult], limit: Int = SearchResultLimit.perSearch) -> SearchResultWindow {
        var window = SearchResultWindow(limit: limit)
        window.all = rows.sorted(by: SearchResultMerge.precedes)
        window.totalMatched = rows.count
        return window
    }
}
