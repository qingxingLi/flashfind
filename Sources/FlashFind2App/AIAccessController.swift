import Combine
import FlashFindCore

@MainActor
final class AIAccessController: ObservableObject {

    @Published private(set) var saved: AIAccessSettings = .initial
    @Published private(set) var draft: AIAccessSettings = .initial
    @Published private(set) var message: String?

    private let preferences: any ClientPreferences
    private let isPreview: Bool
    private let fixtureMode: Bool

    init(preferences: any ClientPreferences, isPreview: Bool, fixtureMode: Bool) {
        self.preferences = preferences
        self.isPreview = isPreview
        self.fixtureMode = fixtureMode
    }

    var isDirty: Bool { draft != saved }

    var canSave: Bool { draft.canSave && isDirty }


    func load() {
        saved = AIAccessStore.load(from: preferences)
        draft = saved
        message = nil
    }


    func setEnabled(_ value: Bool) {
        draft = draft.settingEnabled(value)
        message = nil
    }

    func setSource(_ id: String, allowed: Bool) {
        draft = draft.settingSource(id, allowed: allowed)
        message = nil
    }

    func discard() {
        draft = saved
        message = nil
    }


    func save(existing: Set<String>) {
        guard !isPreview || fixtureMode else {
            message = "UI 预览不修改真实设置"
            return
        }
        let pruned = draft.pruned(against: existing)
        guard pruned.canSave else {
            message = "开启 AI 访问时至少要选择一个来源"
            return
        }
        guard AIAccessStore.save(pruned, to: preferences) else {
            message = "设置没有保存成功"
            return
        }
        saved = pruned
        draft = pruned
        message = nil
    }

    func forgetSources(notExisting existing: Set<String>) {
        let prunedSaved = saved.pruned(against: existing)
        guard prunedSaved != saved else { return }
        guard AIAccessStore.save(prunedSaved, to: preferences) else {
            message = "设置没有保存成功"
            return
        }
        saved = prunedSaved
        draft = draft.pruned(against: existing)
    }


    func decision(requested: [String]?, existing: Set<String>) -> PermissionDecision {
        saved.decision(requested: requested, existing: existing)
    }
}
