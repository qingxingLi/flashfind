import Foundation

public struct PinnedResults: Identifiable, Equatable, Sendable {

    public let id: UUID

    public let query: String

    public let rows: [SearchResult]

    public let totalMatched: Int

    public let locationTitle: String?

    public let fileType: SearchFileTypeCatalog.FileType?

    public let location: SearchTarget

    public init(id: UUID = UUID(),
                query: String,
                rows: [SearchResult],
                totalMatched: Int,
                locationTitle: String?,
                fileType: SearchFileTypeCatalog.FileType? = nil,
                location: SearchTarget = .unrestricted) {
        self.id = id
        self.query = query
        self.rows = rows
        self.totalMatched = max(totalMatched, rows.count)
        self.locationTitle = locationTitle
        self.fileType = fileType
        self.location = location
    }

    public func rows(fileType: SearchFileTypeCatalog.FileType?,
                     location: SearchTarget) -> [SearchResult] {
        SearchResultFilter.rows(rows, fileType: fileType, location: location)
    }

    public func visibleCount(fileType: SearchFileTypeCatalog.FileType?,
                             location: SearchTarget) -> Int {
        guard fileType != nil || !isUnrestricted(location) else { return rows.count }
        return rows(fileType: fileType, location: location).count
    }

    private func isUnrestricted(_ location: SearchTarget) -> Bool {
        if case .unrestricted = location { return true }
        return false
    }

    public var title: String {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "搜索结果" : trimmed
    }

    public var countText: String { countText(matching: rows.count) }

    public func countText(matching count: Int) -> String {
        if totalMatched > count, !rows.isEmpty { return "\(count) / \(totalMatched) 项" }
        return "\(count) 项"
    }

    public var isEmpty: Bool { rows.isEmpty }

    public func windowHeight(rowCount: Int, rowHeight: CGFloat) -> CGFloat {
        PinnedWindowPlacement.height(rows: rowCount, rowHeight: rowHeight)
    }
}
