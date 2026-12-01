import Foundation
import FlashFindCore

// ─────────────────────────────────────────────────────────────────────────────
// 搜索历史 与「也搜索文件内容」开关（用户 2026-11-28 定：历史做，常用条件不做）
//
// 判定与存储格式在 Core（`SearchHistory` / `ContentSearchPreference`），
// 这里只做三件事：什么时候记、写回 preferences、把状态灌给 provider。
// ─────────────────────────────────────────────────────────────────────────────

extension AppModel {
    /// 预览态不写真实 defaults（与 `setShowExperimentalSources` 同一个闸门）。
    private var historyWritable: Bool { !AppEnvironment.isPreview || fixtureMode }

    /// 记下**当前查询词**。调用点是「用户真的打开了一条结果」——
    /// 见 `AppModel.open`，理由写在那里。
    func recordSearchHistory() {
        guard historyWritable else { return }
        let next = searchHistory.recording(query)
        guard next != searchHistory else { return }
        searchHistory = next
        next.save(to: preferences)
    }

    /// 点历史里的一条：填回输入框并立刻重搜。
    func applySearchHistory(_ text: String) {
        guard historyWritable else { return }
        // ★ 改 `query` 会触发视图里的 `.onChange` → `changedQuery()`；
        //   只有「填的还是原来那个词」时 onChange 不会来，才需要自己补一次。
        //   两边都调会白搜一轮 NAS。
        let same = query == text
        query = text
        if same { changedQuery(remote: true) }
        NotificationCenter.default.post(name: .focusFlashFindField, object: nil)
    }

    func removeSearchHistoryItem(_ text: String) {
        guard historyWritable else { return }
        let next = searchHistory.removing(text)
        guard next != searchHistory else { return }
        searchHistory = next
        next.save(to: preferences)
    }

    func clearSearchHistory() {
        guard historyWritable else { return }
        let next = searchHistory.cleared()
        guard next != searchHistory else { return }
        searchHistory = next
        next.save(to: preferences)
    }

    /// 开关「也搜索文件内容」。改完立刻灌给 provider；
    /// 正在搜的话顺手重来一次——否则用户关掉设置回来看见的还是旧结果。
    func setIncludeContentSearch(_ value: Bool) {
        guard historyWritable else { status = "UI 预览不修改真实设置"; return }
        guard value != includeContentSearch else { return }
        includeContentSearch = value
        preferences.set(value, forKey: ContentSearchPreference.storageKey)
        applyLocalScopeToProvider()
        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { changedQuery(remote: true) }
    }
}
