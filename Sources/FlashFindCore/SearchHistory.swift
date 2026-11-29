import Foundation

/// 最近搜索过的关键词（用户 2026-11-28 拍板：历史要做，常用条件不做）。
///
/// 存什么：**只存查询词**。不存结果、不存路径、不存来源 —— 这份东西没有排查
/// 价值，只用来「一键重搜」，多存一个字都是隐私风险，也绝不进诊断导出。
///
/// 什么时候记：用户**真的打开了一条结果**（见 `AppModel.open`）。不按击键记，
/// 否则 `报`、`报告`、`报告a` 会把历史撑成一堆前缀；也不按「搜过」记，
/// 否则一次手滑的错词会一直躺在里面。
public struct SearchHistory: Equatable, Sendable {
    public static let storageKey = "ff2.searchHistory.v1"
    /// 上限 20 条：再多就得滚动着找，历史本身变成负担。
    public static let limit = 20
    /// 单条最长：更长的输入本来也不像「常用词」，还会把弹层撑变形。
    static let maxQueryLength = 120

    public private(set) var queries: [String]

    public init(queries: [String] = []) {
        // 读盘时也走一遍规整：旧版本或手改的 defaults 里可能有空串、重复、超长。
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

    /// 记一条：**移到最前**（同一条旧记录删掉），超出上限的截尾。
    ///
    /// 大小写不同视作同一条（`PDF` 与 `pdf` 不占两格），但**保留用户最后一次的写法**。
    public func recording(_ raw: String) -> SearchHistory {
        guard let query = Self.normalize(raw) else { return self }
        var next = queries.filter { $0.lowercased() != query.lowercased() }
        next.insert(query, at: 0)
        return SearchHistory(queries: Array(next.prefix(Self.limit)))
    }

    public func removing(_ query: String) -> SearchHistory {
        SearchHistory(queries: queries.filter { $0 != query })
    }

    public func cleared() -> SearchHistory { SearchHistory() }

    /// 空串与纯空白不记；超长的截断（不丢，截断后仍可重搜）。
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

/// 「也搜索文件内容」开关（用户 2026-11-28 同意，**仅本机**）。
///
/// 默认关：内容命中的结果**文件名里没有查询词**，打开后列表会突然出现
/// 「看着不像在搜的东西」的行 —— 这必须是用户自己选的，不能悄悄替她打开。
/// NAS 不参与（设备侧只按文件名过滤，客户端拿不到内容）。
public enum ContentSearchPreference {
    public static let storageKey = "ff2.contentSearch.v1"
    public static let defaultValue = false

    /// ★ 用 `object(forKey:)` 判，而不是 `bool(forKey:)`：后者分不清「没设过」
    /// 与「显式关掉」，而这里两者都要如实读出来（R01 同一条坑）。
    public static func resolve(stored: Any?) -> Bool {
        stored as? Bool ?? defaultValue
    }

    public static func load(from preferences: any ClientPreferences) -> Bool {
        resolve(stored: preferences.object(forKey: storageKey))
    }
}
