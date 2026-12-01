import AppKit
import FlashFindCore

// ─────────────────────────────────────────────────────────────────────────────
// 上手导览的演示态（用户 2026-11-29 定案）
//
// 「聚光灯 + 真实的软件动画 + 通用数据」：导览期间**就在真实搜索面板上**演示，
// 但搜索只跑 Core 里的 `TourDemo` 固定清单、左侧栏换成假位置，
// 用户自己的文件与来源一个都不出现。
// ─────────────────────────────────────────────────────────────────────────────

extension AppModel {
    /// 导览的侧边栏条目（假的音乐库/影视库，不碰真实来源）。
    var tourSidebarEntries: [SearchSidebar.Entry] { TourDemo.locations }

    /// 进入演示态：清掉真实查询与结果，侧边栏与结果都切到演示数据。
    func enterTourDemo() {
        tourDemoActive = true
        tokenBar = .empty
        invalidate()
    }

    /// 退出演示态：恢复真实搜索（查询与结果一起清掉，避免把演示数据留在界面上）。
    func exitTourDemo() {
        tourDemoActive = false
        query = ""
        invalidate()
    }

    /// 演示第 2 步：把位置切到「音乐库」。
    func tourSelectMusicLocation() {
        tokenBar.setLocation(TourDemo.locations[1].target)
        changedQuery()
    }

    /// 演示第 3 步：只看音频。
    func tourSelectMusicType() {
        if let music = SearchFileTypeCatalog.all.first(where: { $0.title == "音乐" }) {
            tokenBar.setFileType(music)
        }
        changedQuery()
    }

    /// 演示第 4 步：选中第一条。
    func tourSelectFirstRow() {
        selected = results.first?.id
    }

    /// 演示第 6 步：关掉钉住的窗口。
    func tourClosePinned() {
        PinnedResultsWindows.shared.closeAll()
    }
}
