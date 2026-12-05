import Foundation

public enum SearchSidebar {

    public struct Entry: Identifiable, Hashable, Sendable {
        public let id: String

        public let title: String

        public let subtitle: String?

        public let target: SearchTarget

        public init(id: String, title: String, subtitle: String? = nil,
                    target: SearchTarget) {
            self.id = id
            self.title = title
            self.subtitle = subtitle
            self.target = target
        }
    }

    public static func entries(from items: [SearchCommandItem]) -> [Entry] {
        items.compactMap { item in
            guard case .search(let target) = item.action else { return nil }
            return Entry(id: item.id, title: item.title, subtitle: item.subtitle,
                         target: target)
        }
    }

    public static func subtitleRows(_ entries: [Entry]) -> [Bool] {
        entries.map { !($0.subtitle ?? "").isEmpty }
    }

    public static func selectedID(for location: SearchTarget, in entries: [Entry]) -> String? {
        let candidateID: String
        switch location {
        case .unrestricted: candidateID = SearchCommandCatalog.allItemID
        case .local: candidateID = SearchCommandCatalog.localItemID
        case .sourceRoot(let sourceID, let root):
            candidateID = SearchCommandCatalog.locationItemID(sourceID: sourceID, root: root)
        }
        return entries.contains { $0.id == candidateID } ? candidateID : nil
    }

    public static func selectedTitle(for location: SearchTarget, in entries: [Entry]) -> String? {
        guard let id = selectedID(for: location, in: entries) else { return nil }
        return entries.first { $0.id == id }?.title
    }

    public static func limitedLocationTitle(for location: SearchTarget,
                                            in entries: [Entry]) -> String? {
        if case .unrestricted = location { return nil }
        return selectedTitle(for: location, in: entries)
    }
}

public enum SearchEmptyHint {

    public static func title(query: String) -> String {
        "没有找到“\(query)”"
    }

    public static func detail(locationTitle: String?) -> String {
        guard let locationTitle, !locationTitle.isEmpty else {
            return "试试更短的关键词，或换个位置再找"
        }
        return "“\(locationTitle)”里没有匹配的文件。试试更短的关键词，或换回“全部位置”"
    }

    public enum Action: String, CaseIterable, Sendable, Identifiable {
        case clearFileType
        case widenLocation

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .clearFileType: return "不限文件类型"
            case .widenLocation: return "换回全部位置"
            }
        }
    }

    public static func actions(hasFileType: Bool, hasLocation: Bool) -> [Action] {
        var actions: [Action] = []
        if hasFileType { actions.append(.clearFileType) }
        if hasLocation { actions.append(.widenLocation) }
        return actions
    }
}
