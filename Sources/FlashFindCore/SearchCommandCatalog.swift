import Foundation

public enum SearchTarget: Hashable, Sendable {
    case unrestricted
    case local
    case sourceRoot(sourceID: String, root: String)

    public var sourceID: String? {
        switch self {
        case .unrestricted, .local: return nil
        case .sourceRoot(let id, _): return id
        }
    }

}

public enum SearchCommandKind: String, Hashable, Sendable, CaseIterable {
    case location
    case fileType
}

public enum SearchFileTypeCatalog {

    public struct FileType: Hashable, Sendable, Identifiable {
        public let id: String
        public let title: String
        public let formatWord: String

        public init(id: String, title: String, formatWord: String) {
            self.id = id
            self.title = title
            self.formatWord = formatWord
        }
    }

    public static let all: [FileType] = [
        FileType(id: "type:pdf", title: "pdf", formatWord: "pdf"),
        FileType(id: "type:word", title: "word", formatWord: "doc"),
        FileType(id: "type:excel", title: "excel", formatWord: "xls"),
        FileType(id: "type:ppt", title: "ppt", formatWord: "ppt"),
        FileType(id: "type:photo", title: "照片", formatWord: "照片"),
        FileType(id: "type:video", title: "视频", formatWord: "视频"),
        FileType(id: "type:music", title: "音乐", formatWord: "音乐"),
        FileType(id: "type:archive", title: "压缩包", formatWord: "压缩包"),
        FileType(id: "type:document", title: "文档", formatWord: "文档"),
    ]
}

public struct SearchCommandItem: Identifiable, Hashable, Sendable {
    public enum Action: Hashable, Sendable {
        case search(SearchTarget)
        case filterFileType(SearchFileTypeCatalog.FileType)
        case openSettings
    }

    public let id: String
    public let title: String
    public let subtitle: String?
    public let action: Action

    public init(id: String, title: String, subtitle: String? = nil, action: Action) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.action = action
    }
}

public enum SearchCommandCatalog {

    public struct SourceEntry: Hashable, Sendable {
        public let sourceID: String
        public let displayName: String
        public let roots: [String]
        public let ready: Bool

        public init(sourceID: String, displayName: String, roots: [String], ready: Bool) {
            self.sourceID = sourceID
            self.displayName = displayName
            self.roots = roots
            self.ready = ready
        }

        public var locationSubtitle: String {
            ready ? displayName : displayName + " · 未连接"
        }
    }

    public static let localItemID = "target:local"
    public static let allItemID = "target:all"
    public static let settingsItemID = "command:openSettings"

    public static func locationItemID(sourceID: String, root: String) -> String {
        "target:\(sourceID):\(root)"
    }

    public static let maximumVisibleRows = SearchCommandNumbering.numberedLimit + 1

    public static func items(kind: SearchCommandKind,
                             sources: [SourceEntry],
                             includeLocal: Bool,
                             includeSettings: Bool = true) -> [SearchCommandItem] {
        var out: [SearchCommandItem] = []
        switch kind {
        case .location:
            out.append(SearchCommandItem(id: allItemID, title: "全部位置",
                                          action: .search(.unrestricted)))
            if includeLocal {
                out.append(SearchCommandItem(id: localItemID, title: "此 Mac",
                                              action: .search(.local)))
            }
            for source in sources {
                for root in source.roots {
                    out.append(SearchCommandItem(id: locationItemID(sourceID: source.sourceID, root: root),
                                                  title: SearchTargetLabel.rootName(root),
                                                  subtitle: source.locationSubtitle,
                                                  action: .search(.sourceRoot(sourceID: source.sourceID, root: root))))
                }
            }
        case .fileType:
            for type in SearchFileTypeCatalog.all {
                out.append(SearchCommandItem(id: type.id, title: type.title,
                                              action: .filterFileType(type)))
            }
        }
        if includeSettings {
            out.append(SearchCommandItem(id: settingsItemID, title: "打开设置…",
                                          action: .openSettings))
        }
        return out
    }

    public static func filter(_ items: [SearchCommandItem], by text: String) -> [SearchCommandItem] {
        let needle = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return items }
        return items.filter { item in
            if item.title.range(of: needle, options: [.caseInsensitive]) != nil { return true }
            if let subtitle = item.subtitle,
               subtitle.range(of: needle, options: [.caseInsensitive]) != nil { return true }
            return false
        }
    }
}

public enum SearchCommandNumbering {

    public static let numberedLimit = 9

    public static func keys(in items: [SearchCommandItem]) -> [Int?] {
        var out = [Int?](repeating: nil, count: items.count)
        var next = 1
        for index in items.indices {
            if items[index].id == SearchCommandCatalog.settingsItemID {
                out[index] = 0
                continue
            }
            guard next <= numberedLimit else { continue }
            out[index] = next
            next += 1
        }
        return out
    }

    public static func key(for index: Int, in items: [SearchCommandItem]) -> Int? {
        guard items.indices.contains(index) else { return nil }
        return keys(in: items)[index]
    }

    public static func index(forKey key: Int, in items: [SearchCommandItem]) -> Int? {
        guard (0...numberedLimit).contains(key) else { return nil }
        if key == 0 {
            return items.lastIndex { $0.id == SearchCommandCatalog.settingsItemID }
        }
        return keys(in: items).firstIndex { $0 == key }
    }
}

public struct SearchTokenBar: Hashable, Sendable {

    public enum Slot: Hashable, Sendable {
        case location
        case fileType
    }

    public var location: SearchTarget
    public var fileType: SearchFileTypeCatalog.FileType?
    private var lastSet: Slot?

    public init(location: SearchTarget = .unrestricted,
                fileType: SearchFileTypeCatalog.FileType? = nil,
                lastSet: Slot? = nil) {
        self.location = location
        self.fileType = fileType
        self.lastSet = lastSet
    }

    public static let empty = SearchTokenBar()

    public var hasLocation: Bool {
        if case .unrestricted = location { return false }
        return true
    }
    public var hasFileType: Bool { fileType != nil }
    public var isEmpty: Bool { !hasLocation && !hasFileType }

    public mutating func setLocation(_ target: SearchTarget) {
        location = target
        lastSet = .location
    }

    public mutating func setFileType(_ type: SearchFileTypeCatalog.FileType) {
        fileType = type
        lastSet = .fileType
    }

    public mutating func clear(_ slot: Slot) {
        switch slot {
        case .location: location = .unrestricted
        case .fileType: fileType = nil
        }
        if lastSet == slot { lastSet = nil }
    }

    public func slotToRemoveOnBackspace(keywordEmpty: Bool) -> Slot? {
        guard keywordEmpty else { return nil }
        if lastSet == .fileType, hasFileType { return .fileType }
        if lastSet == .location, hasLocation { return .location }
        if hasFileType { return .fileType }
        if hasLocation { return .location }
        return nil
    }

    public struct Token: Hashable, Sendable, Identifiable {
        public let slot: Slot
        public let label: String
        public init(slot: Slot, label: String) {
            self.slot = slot
            self.label = label
        }
        public var id: Slot { slot }
    }

    public var tokens: [Token] {
        var out: [Token] = []
        if let label = SearchTargetLabel.label(for: location) { out.append(Token(slot: .location, label: label)) }
        if let type = fileType { out.append(Token(slot: .fileType, label: type.title)) }
        return out
    }

    public var labels: [String] { tokens.map(\.label) }

    public func searchText(keyword: String) -> String {
        let word = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let type = fileType else { return word }
        guard !word.isEmpty else { return type.formatWord }
        return word + " " + type.formatWord
    }
}

public enum SearchTargetLabel {
    public static func rootName(_ root: String) -> String {
        let trimmed = root.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return trimmed }
        if let volume = NASScopeLabel.volumeRootName(trimmed) { return volume }
        let segments = trimmed.split(separator: "/", omittingEmptySubsequences: true)
        return segments.last.map(String.init) ?? trimmed
    }

    public static func label(for target: SearchTarget) -> String? {
        switch target {
        case .unrestricted: return nil
        case .local: return "此 Mac"
        case .sourceRoot(_, let root): return rootName(root)
        }
    }
}
