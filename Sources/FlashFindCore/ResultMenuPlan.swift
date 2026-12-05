import Foundation

public enum ResultMenuItem: String, CaseIterable, Sendable, Hashable, Identifiable {
    case open
    case reveal
    case quickLook
    case downloadAndOpen
    case downloadToFolder
    case copyPath
    case copyWebLink
    case copyName

    public var id: String { rawValue }

    public enum Section: Int, Sendable, Comparable {
        case action = 0
        case transfer = 1
        case clipboard = 2
        public static func < (lhs: Section, rhs: Section) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    public var section: Section {
        switch self {
        case .open, .reveal, .quickLook: return .action
        case .downloadAndOpen, .downloadToFolder: return .transfer
        case .copyPath, .copyWebLink, .copyName: return .clipboard
        }
    }
}

public enum ResultMenuPlan {
    public static func items(for result: SearchResult) -> [ResultMenuItem] {
        guard result.sourceType == .nas else {
            return [.open, .reveal, .quickLook, .copyPath, .copyName]
        }
        var items: [ResultMenuItem] = [.open, .reveal, .quickLook, .downloadAndOpen, .downloadToFolder, .copyPath]
        if result.hasWebOpenTarget { items.append(.copyWebLink) }
        items.append(.copyName)
        return items
    }

    public static func separatorBefore(_ item: ResultMenuItem, in items: [ResultMenuItem]) -> Bool {
        guard let index = items.firstIndex(of: item), index > 0 else { return false }
        return items[index - 1].section != item.section
    }
}

public enum ResultDownloadRoute: Equatable, Sendable {
    case deviceDownload
    case localCopy
    case unsupported(String)
}

public enum ResultDownloadRouting {
    public static func route(for result: SearchResult, vendor: NASSourceConfig.Vendor?,
                             hasLocalPath: Bool = false) -> ResultDownloadRoute {
        guard let vendor else {
            return .unsupported("这个结果的来源已下线，无法下载")
        }
        if vendor == .fnos { return .deviceDownload }
        if result.hasWebOpenTarget && !hasLocalPath {
            return .unsupported("这个来源的文件在网页上，没有可下载的本机路径；按 Return 用浏览器打开")
        }
        return .localCopy
    }
}
