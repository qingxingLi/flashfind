import Foundation

/// 结果行上那枚「最后修改时间」的文案。
///
/// 为什么要有它：列表的排序**由修改时间参与决定**（`SearchRanking` 里时间项占
/// 0.28），但行里一直只印名字与路径 —— 用户看得见顺序、看不见顺序的依据。
/// 同名文件在本机与两台 NAS 上各有一条时，这枚时间就是「该点哪一条」的唯一线索。
///
/// ## 近的用相对、远的用绝对
///
/// 一周内说「3 天前」比「2026-11-25」更快读懂；再往前则相反 ——
/// 「11 个月前」既不精确也不好看，直接给日期。
///
/// ## 未来时间按「刚刚」处理
///
/// NAS 与 Mac 的时钟差几分钟很常见，设备时间略超前时 `now - modified` 是负数。
/// 显示「-1 天前」或一个未来日期只会让人以为排序坏了。
public enum ResultAgeText {

    /// - Parameters:
    ///   - modified: 设备/索引给的修改时间；为 nil（设备没给）时返回 nil，
    ///     行里就**什么都不显示**——不要用「未知」占位。
    ///   - now: 同一次渲染里所有行共用同一个值，否则同一屏会出现
    ///     「3 天前 / 4 天前」这种自相矛盾的漂移。
    public static func relative(modified: Date?, now: Date) -> String? {
        guard let modified else { return nil }
        let seconds = now.timeIntervalSince(modified)
        if seconds < 60 { return "刚刚" }
        if seconds < 3_600 { return "\(Int(seconds / 60)) 分钟前" }
        if seconds < 86_400 { return "\(Int(seconds / 3_600)) 小时前" }
        if seconds < 7 * 86_400 { return "\(Int(seconds / 86_400)) 天前" }
        return dateFormatter.string(from: modified)
    }

    /// 只在这里出现一次：`yyyy-MM-dd` 可排序、无歧义，也不随语言变化。
    ///
    /// 时区用系统的：用户问的是「我这边哪天」，不是 UTC 哪天。
    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
}
