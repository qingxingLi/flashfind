import Foundation

public enum TourDemo {

    public struct Item: Sendable {
        public let name: String
        public let bytes: Int64

        public let daysAgo: Int
        public init(name: String, bytes: Int64, daysAgo: Int) {
            self.name = name; self.bytes = bytes; self.daysAgo = daysAgo
        }
    }

    public static let items: [Item] = [
        Item(name: "音乐会现场-钢琴独奏.flac", bytes: 48_234_496, daysAgo: 1),
        Item(name: "夏日海边-轻音乐.mp3", bytes: 8_912_896, daysAgo: 2),
        Item(name: "音乐节宣传片.mov", bytes: 156_237_824, daysAgo: 4),
        Item(name: "夜曲-钢琴版.mp3", bytes: 7_340_032, daysAgo: 6),
        Item(name: "音乐专辑封面.jpg", bytes: 1_248_512, daysAgo: 9),
        Item(name: "音乐榜单-年度十佳.txt", bytes: 3_072, daysAgo: 14),
        Item(name: "背景音乐素材包.zip", bytes: 92_274_688, daysAgo: 20),
        Item(name: "音乐播放列表备份.json", bytes: 24_576, daysAgo: 31),
    ]

    public static let locations: [SearchSidebar.Entry] = [
        SearchSidebar.Entry(id: "demo:all", title: "全部位置", subtitle: nil, target: .unrestricted),
        SearchSidebar.Entry(id: "demo:music", title: "音乐库", subtitle: "演示 · NAS", target: .unrestricted),
        SearchSidebar.Entry(id: "demo:movie", title: "影视库", subtitle: "演示 · NAS", target: .unrestricted),
        SearchSidebar.Entry(id: "demo:mac", title: "此 Mac", subtitle: nil, target: .unrestricted),
    ]

    public static func results(matching query: String, fileType: TourDemoFileType?, now: Date = Date()) -> [SearchResult] {
        items.enumerated().compactMap { index, item in
            let ext = ParsedSearchQuery.extensionOf(item.name)
            if let fileType, !fileType.extensions.contains(ext) { return nil }
            var row = SearchResult(id: "tour-demo-\(index)",
                                   name: item.name,
                                   relativePath: "演示数据/" + item.name,
                                   sourceID: SearchSource.local.id,
                                   sourceName: "演示数据",
                                   kind: "file",
                                   size: item.bytes,
                                   localURL: nil,
                                   rank: 2)
            row.modifiedDate = now.addingTimeInterval(-86_400 * Double(item.daysAgo))
            row.score = SearchRanking.score(name: item.name, path: row.relativePath, query: query,
                                            modified: row.modifiedDate, now: now).score
            return row
        }
    }
}

public struct TourDemoFileType: Sendable, Equatable {
    public let extensions: [String]
    public init(extensions: [String]) { self.extensions = extensions }
}

public enum TourScript {
    public enum Step: Int, CaseIterable, Sendable, Identifiable {
        case search = 0
        case location
        case fileType
        case select
        case pin
        case close

        public var id: Int { rawValue }

        public var caption: String {
            switch self {
            case .search: return "输入即搜：本机与 NAS 同时查，按相关度与修改时间排序。"
            case .location: return "切换搜索位置：选「音乐库」，就只在这里找。"
            case .fileType: return "按类型筛：选「音乐」，只看音频。"
            case .select: return "↓ 选中结果，回车打开、空格预览。"
            case .pin: return "点图钉把这批结果钉在桌面上，搜索框空出来接着搜。"
            case .close: return "⌘W 或点 × 关掉钉住的窗口。"
            }
        }

        public var target: TourTarget? {
            switch self {
            case .search: return .searchField
            case .location: return .sidebar
            case .fileType: return .typeBar
            case .select: return .firstRow
            case .pin: return .pinButton
            case .close: return .pinnedWindow
            }
        }

    }

    public static var stepCount: Int { Step.allCases.count }
}

public enum TourTarget: String, Sendable {
    case searchField
    case typeBar
    case sidebar
    case firstRow
    case pinButton
    case pinnedWindow
}

public enum TourTargetRect {
    public static func highlight(for target: TourTarget,
                                 field: CGRect?, results: CGRect?, pinned: CGRect?,
                                 layout: TourLayout) -> CGRect? {
        guard let rect = rect(for: target, field: field, results: results, pinned: pinned,
                              layout: layout) else { return nil }
        return rect.insetBy(dx: -layout.highlightPadding, dy: -layout.highlightPadding)
    }

    public static func rect(for target: TourTarget,
                            field: CGRect?, results: CGRect?, pinned: CGRect?,
                            layout: TourLayout) -> CGRect? {
        switch target {
        case .searchField:
            return field
        case .typeBar:
            guard let results else { return nil }
            return CGRect(x: results.minX, y: results.maxY - layout.typeBarHeight,
                          width: results.width, height: layout.typeBarHeight)
        case .sidebar:
            guard let results else { return nil }
            return CGRect(x: results.minX, y: results.minY,
                          width: layout.sidebarWidth, height: results.height - layout.typeBarHeight)
        case .firstRow:
            guard let results else { return nil }
            let top = results.maxY - layout.typeBarHeight - layout.listPadding
            return CGRect(x: results.minX + layout.sidebarWidth, y: top - layout.rowHeight,
                          width: results.width - layout.sidebarWidth, height: layout.rowHeight)
        case .pinButton:
            guard let results else { return nil }
            return CGRect(x: results.maxX - layout.pinInset - layout.pinSize,
                          y: results.maxY - layout.typeBarHeight + (layout.typeBarHeight - layout.pinSize) / 2,
                          width: layout.pinSize, height: layout.pinSize)
        case .pinnedWindow:
            return pinned
        }
    }
}

extension TourTargetRect {

    public static func point(for target: TourTarget,
                             field: CGRect?, results: CGRect?, pinned: CGRect?,
                             layout: TourLayout) -> CGPoint? {
        guard let rect = rect(for: target, field: field, results: results, pinned: pinned,
                              layout: layout) else { return nil }
        switch target {
        case .sidebar:
            let top = rect.maxY - layout.sidebarPadding
            let centerY = top - (CGFloat(layout.musicLocationRow) + 0.5)
                * (layout.sidebarRowHeight + layout.sidebarRowSpacing)
            return CGPoint(x: rect.minX + layout.sidebarWidth / 2, y: centerY)
        case .typeBar:
            let pinBlock = layout.pinSize + 0.5 + (layout.fieldInsetForPinTrailing)
            let spacing = layout.typeSegmentSpacing * CGFloat(layout.typeSegmentCount - 1)
            let available = rect.width - layout.typeBarInset - pinBlock - spacing
            let segment = max(1, available / CGFloat(layout.typeSegmentCount))
            let x = rect.minX + layout.typeBarInset
                + CGFloat(layout.musicSegmentIndex) * (segment + layout.typeSegmentSpacing)
                + segment / 2
            return CGPoint(x: x, y: rect.midY)
        case .searchField:
            return CGPoint(x: rect.minX + rect.width * 0.22, y: rect.midY)
        case .pinnedWindow:

            return CGPoint(x: rect.maxX - 18, y: rect.maxY - 18)
        case .firstRow, .pinButton:
            return CGPoint(x: rect.midX, y: rect.midY)
        }
    }
}

public struct TourLayout: Sendable {
    public var typeBarHeight: CGFloat
    public var sidebarWidth: CGFloat
    public var sidebarRowHeight: CGFloat
    public var sidebarRowSpacing: CGFloat
    public var sidebarPadding: CGFloat
    public var rowHeight: CGFloat
    public var listPadding: CGFloat
    public var pinSize: CGFloat
    public var pinInset: CGFloat
    public var highlightPadding: CGFloat
    public var typeSegmentCount: Int
    public var musicSegmentIndex: Int
    public var typeBarInset: CGFloat
    public var typeSegmentSpacing: CGFloat
    public var musicLocationRow: Int
    public var fieldInsetForPinTrailing: CGFloat

    public init(typeBarHeight: CGFloat,
                sidebarWidth: CGFloat,
                sidebarRowHeight: CGFloat,
                sidebarRowSpacing: CGFloat,
                sidebarPadding: CGFloat,
                rowHeight: CGFloat,
                listPadding: CGFloat,
                pinSize: CGFloat,
                pinInset: CGFloat,
                highlightPadding: CGFloat,
                typeSegmentCount: Int,
                musicSegmentIndex: Int,
                typeBarInset: CGFloat,
                typeSegmentSpacing: CGFloat,
                musicLocationRow: Int,
                fieldInsetForPinTrailing: CGFloat) {
        self.typeBarHeight = typeBarHeight
        self.sidebarWidth = sidebarWidth
        self.sidebarRowHeight = sidebarRowHeight
        self.sidebarRowSpacing = sidebarRowSpacing
        self.sidebarPadding = sidebarPadding
        self.rowHeight = rowHeight
        self.listPadding = listPadding
        self.pinSize = pinSize
        self.pinInset = pinInset
        self.highlightPadding = highlightPadding
        self.typeSegmentCount = typeSegmentCount
        self.musicSegmentIndex = musicSegmentIndex
        self.typeBarInset = typeBarInset
        self.typeSegmentSpacing = typeSegmentSpacing
        self.musicLocationRow = musicLocationRow
        self.fieldInsetForPinTrailing = fieldInsetForPinTrailing
    }
}
