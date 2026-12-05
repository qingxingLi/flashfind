import Foundation

public enum LastWindowClosePolicy {

    public static func shouldRestoreSearchPanel(hasOtherVisibleWindow: Bool) -> Bool {
        !hasOtherVisibleWindow
    }

    public static let automaticTerminationDisabledReason =
        "闪寻常驻：窗口全部关闭后靠全局快捷键唤起，不应被系统回收"
}
