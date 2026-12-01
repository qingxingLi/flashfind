import Foundation

/// 上手导览用的**演示数据**：全部是"大路货"，与用户自己的文件无关。
///
/// 用户 2026-11-29 的要求原话：「演示的时候所有数据换成通用的内容，
/// 而不是涉及我电脑资料的内容，如搜索音乐等大路边的一些东西」。
///
/// 所以这里是一组音乐/视频/图片，文件名里带「音乐」，搜「音乐」就能命中；
/// 类型覆盖音频、视频、图片，正好演示「只看某一种文件」。
public enum TourDemo {

    public struct Item: Sendable {
        public let name: String
        public let bytes: Int64
        /// 距今天数：让排序里「最近改过的在前」也看得出来。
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

    /// 演示里「搜索位置」用的假来源（不碰用户真实 NAS/共享）。
    public static let locations: [SearchSidebar.Entry] = [
        SearchSidebar.Entry(id: "demo:all", title: "全部位置", subtitle: nil, target: .unrestricted),
        SearchSidebar.Entry(id: "demo:music", title: "音乐库", subtitle: "演示 · NAS", target: .unrestricted),
        SearchSidebar.Entry(id: "demo:movie", title: "影视库", subtitle: "演示 · NAS", target: .unrestricted),
        SearchSidebar.Entry(id: "demo:mac", title: "此 Mac", subtitle: nil, target: .unrestricted),
    ]

    /// 演示结果行。关键词不参与过滤（输入什么都有东西可点），类型过滤参与
    /// （那正是「只看某一种文件」要展示的效果）。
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

/// 演示里「类型限定」的最小表达：一组扩展名。
///
/// 不复用 `SearchFileTypeCatalog.FileType`（那带着 UI 文案），
/// App 层把选中的类型换成一串扩展名传进来即可。
public struct TourDemoFileType: Sendable, Equatable {
    public let extensions: [String]
    public init(extensions: [String]) { self.extensions = extensions }
}

/// 导览剧本：每一步「演什么、指着哪里、说什么」。
///
/// 判定与文案住 Core（可测），真正的动作由 App 层执行——这样「剧本顺序」
/// 和「动作实现」不会各改一份。
public enum TourScript {
    public enum Step: Int, CaseIterable, Sendable, Identifiable {
        case search = 0
        case location
        case fileType
        case select
        case pin
        case close

        public var id: Int { rawValue }

        /// 这一步在演示什么。动作由程序演（假鼠标点过去），用户只看 + 点「下一步」。
        ///
        /// ★ 2026-11-29 最终口径（用户原话）：「可以出现一个鼠标自己输入音乐，用户只需要
        ///   点击旁边显示的下一步……用户只需要看真机动画演示，手动点击下一步就可以了」。
        ///   所以文案是**旁白**（这一步在发生什么），不是"请你做"。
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

        /// 这一步高亮/箭头指向哪块界面。`nil` = 还没有面板（第一步之前）。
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

/// 界面里要被"聚光灯"照亮的那一块。
public enum TourTarget: String, Sendable {
    case searchField
    case typeBar
    case sidebar
    case firstRow
    case pinButton
    case pinnedWindow
}

/// 把「窗口 frame + 布局常量」换算成屏幕坐标系里的高亮矩形。
///
/// 为什么放 Core：这是**纯几何**，可以被断言（类型栏必须落在结果窗顶部一条带子里，
/// 而不是整个结果窗）。放在 App 层就没人测得了。
public enum TourTargetRect {
    public static func highlight(for target: TourTarget,
                                 field: CGRect?, results: CGRect?, pinned: CGRect?,
                                 padding: CGFloat = TourLayout.highlightPadding) -> CGRect? {
        guard let rect = rect(for: target, field: field, results: results, pinned: pinned) else { return nil }
        return rect.insetBy(dx: -padding, dy: -padding)
    }

    public static func rect(for target: TourTarget,
                            field: CGRect?, results: CGRect?, pinned: CGRect?) -> CGRect? {
        switch target {
        case .searchField:
            return field
        case .typeBar:
            guard let results else { return nil }
            return CGRect(x: results.minX, y: results.maxY - TourLayout.typeBarHeight,
                          width: results.width, height: TourLayout.typeBarHeight)
        case .sidebar:
            guard let results else { return nil }
            return CGRect(x: results.minX, y: results.minY,
                          width: TourLayout.sidebarWidth, height: results.height - TourLayout.typeBarHeight)
        case .firstRow:
            guard let results else { return nil }
            let top = results.maxY - TourLayout.typeBarHeight - TourLayout.listPadding
            return CGRect(x: results.minX + TourLayout.sidebarWidth, y: top - TourLayout.rowHeight,
                          width: results.width - TourLayout.sidebarWidth, height: TourLayout.rowHeight)
        case .pinButton:
            guard let results else { return nil }
            return CGRect(x: results.maxX - TourLayout.pinInset - TourLayout.pinSize,
                          y: results.maxY - TourLayout.typeBarHeight + (TourLayout.typeBarHeight - TourLayout.pinSize) / 2,
                          width: TourLayout.pinSize, height: TourLayout.pinSize)
        case .pinnedWindow:
            return pinned
        }
    }
}

extension TourTargetRect {
    /// 假鼠标该落下的**具体位置**（不是高亮块的几何中心）。
    ///
    /// 为什么不能直接用中心：侧栏的高亮块是**整列**、类型条是**整条**——
    /// 中心点会落在「影视库」和「照片」上，而这一步要演示的是「音乐库」和「音乐」。
    /// 用户看到的就是「鼠标点错位置、结果却变了」（2026-11-30 报障）。
    public static func point(for target: TourTarget,
                             field: CGRect?, results: CGRect?, pinned: CGRect?) -> CGPoint? {
        guard let rect = rect(for: target, field: field, results: results, pinned: pinned) else { return nil }
        switch target {
        case .sidebar:
            let top = rect.maxY - TourLayout.sidebarPadding
            let centerY = top - (CGFloat(TourLayout.musicLocationRow) + 0.5)
                * (TourLayout.sidebarRowHeight + TourLayout.sidebarRowSpacing)
            return CGPoint(x: rect.minX + TourLayout.sidebarWidth / 2, y: centerY)
        case .typeBar:
            let pinBlock = TourLayout.pinSize + 0.5 + (TourLayout.fieldInsetForPinTrailing)
            let spacing = TourLayout.typeSegmentSpacing * CGFloat(TourLayout.typeSegmentCount - 1)
            let available = rect.width - TourLayout.typeBarInset - pinBlock - spacing
            let segment = max(1, available / CGFloat(TourLayout.typeSegmentCount))
            let x = rect.minX + TourLayout.typeBarInset
                + CGFloat(TourLayout.musicSegmentIndex) * (segment + TourLayout.typeSegmentSpacing)
                + segment / 2
            return CGPoint(x: x, y: rect.midY)
        case .searchField:
            return CGPoint(x: rect.minX + rect.width * 0.22, y: rect.midY)
        case .pinnedWindow:
            // 钉住窗右上角的 ×。
            return CGPoint(x: rect.maxX - 18, y: rect.maxY - 18)
        case .firstRow, .pinButton:
            return CGPoint(x: rect.midX, y: rect.midY)
        }
    }
}

/// 与 App 层同值的布局常量。
///
/// ★ 刻意复制：Core 不能依赖 executableTarget 的 `SearchModuleLayout`。
///   这些数字变了会被 `TourTargetRectTests` 发现（测试里写死期望值），
///   但**改一处要改两处**，这是已知代价。
public enum TourLayout {
    /// 与 `SearchModuleLayout.typeBarHeight` **同值**（34）。写错 2pt 就足以让
    /// 「点类型条」那一步的假鼠标落到上一行里去。
    public static let typeBarHeight: CGFloat = 34
    public static let sidebarWidth: CGFloat = 132
    public static let sidebarRowHeight: CGFloat = 32
    public static let sidebarRowSpacing: CGFloat = 2
    public static let sidebarPadding: CGFloat = 8
    public static let rowHeight: CGFloat = 56
    public static let listPadding: CGFloat = 6
    public static let pinSize: CGFloat = 28
    public static let pinInset: CGFloat = 10
    public static let highlightPadding: CGFloat = 8
    /// 类型条：段数（`SearchTypeBar.entries` 一共 10 段）与「音乐」在第几段。
    public static let typeSegmentCount = 10
    public static let musicSegmentIndex = 7
    /// 类型条两端的内缩（`SearchModuleLayout.fieldInset - 8`）。
    public static let typeBarInset: CGFloat = 14
    /// 段与段之间的间距（`SearchResultsToolbar` 的 HStack spacing）。
    public static let typeSegmentSpacing: CGFloat = 4
    /// 侧栏里「音乐库」是第几行（全部位置 / 音乐库 / 影视库 / 此 Mac）。
    public static let musicLocationRow = 1
    /// 图钉那一侧的尾部留白（`SearchModuleLayout.fieldInset - 10`）。
    public static let fieldInsetForPinTrailing: CGFloat = 12
}
