import Foundation

/// 「按 Return 搜索 NAS」提示的纯判定与文案，供 App 层薄接线。
/// 打字阶段 NAS 不会自动搜索，必须给用户一个明确的下一步引导。
public enum RemoteSearchPrompt {
    public static let emptyTitle = "按 Return 搜索 NAS"
    public static let actionTitle = "立即搜索 NAS"
    public static let statusTitle = "↵ 搜索 NAS"

    /// 四条件全满足才提示；不足 2 字符由既有「继续输入以搜索 NAS」承接。
    public static func shouldShow(remoteSearchPending: Bool,
                                  isSearching: Bool,
                                  hasFailure: Bool,
                                  queryAcceptedForNAS: Bool) -> Bool {
        remoteSearchPending && !isSearching && !hasFailure && queryAcceptedForNAS
    }

    /// 回车补搜 NAS 时是否保留本机结果：本机已出结果且不在搜索中才保留。
    /// 防抖窗口内快按回车、或 120ms 刚过但 Spotlight 仍在跑时，
    /// 走 keepLocalResults=false 同步补跑本机 + NAS，避免取消正在跑的本机查询。
    public static func shouldKeepLocalResults(localResultsCurrent: Bool, isSearching: Bool) -> Bool {
        localResultsCurrent && !isSearching
    }

    public static func emptyDetail(nasScopeOnly: Bool) -> String {
        nasScopeOnly
            ? "按回车立即搜索已连接的 NAS"
            : "本机未找到匹配项；按回车立即搜索已连接的 NAS"
    }
}
