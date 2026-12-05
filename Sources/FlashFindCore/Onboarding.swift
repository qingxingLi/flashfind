import Foundation

public enum OnboardingStep: Int, CaseIterable, Sendable, Identifiable {
    case welcome = 0
    case shortcut

    case tour
    case permissions
    case localScope
    case network
    case finish

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .welcome: return "欢迎使用闪寻"
        case .shortcut: return "随时打开闪寻"
        case .tour: return "先看看闪寻怎么用"
        case .permissions: return "允许闪寻找到你的文件"
        case .localScope: return "你想搜索这台 Mac 的哪些位置？"
        case .network: return "添加网络存储"
        case .finish: return "闪寻已经准备好了"
        }
    }

    public var shortTitle: String {
        switch self {
        case .welcome: return "欢迎"
        case .shortcut: return "快捷键"
        case .tour: return "上手导览"
        case .permissions: return "权限"
        case .localScope: return "本地搜索"
        case .network: return "网络存储"
        case .finish: return "完成"
        }
    }

    public var symbol: String {
        switch self {
        case .welcome: return "magnifyingglass"
        case .shortcut: return "keyboard"
        case .tour: return "play.rectangle"
        case .permissions: return "lock.shield"
        case .localScope: return "folder"
        case .network: return "externaldrive.connected.to.line.below"
        case .finish: return "checkmark.circle"
        }
    }

    public var next: OnboardingStep? { OnboardingStep(rawValue: rawValue + 1) }
    public var previous: OnboardingStep? { OnboardingStep(rawValue: rawValue - 1) }

    public var canSkip: Bool { self != .finish }

    public static var count: Int { allCases.count }
}

public struct OnboardingState: Equatable, Sendable {

    public var shortcutConfigured: Bool

    public var shortcutName: String
    public var fullDiskAccessGranted: Bool

    public var localSearchConfigured: Bool

    public var networkSourceNames: [String]

    public var networkLocations: [String]

    public init(shortcutConfigured: Bool, shortcutName: String, fullDiskAccessGranted: Bool,
                localSearchConfigured: Bool, networkSourceNames: [String], networkLocations: [String]) {
        self.shortcutConfigured = shortcutConfigured
        self.shortcutName = shortcutName
        self.fullDiskAccessGranted = fullDiskAccessGranted
        self.localSearchConfigured = localSearchConfigured
        self.networkSourceNames = networkSourceNames
        self.networkLocations = networkLocations
    }

    public static func make(shortcutAvailable: Bool,
                            shortcutName: String,
                            fullDiskAccessGranted: Bool,
                            localEnabled: Bool,
                            localMode: LocalSearchMode,
                            localFolderCount: Int,
                            sources: [NASSourceConfig]) -> OnboardingState {
        let usable = sources.filter { $0.isSearchConfigured }
        return OnboardingState(
            shortcutConfigured: shortcutAvailable,
            shortcutName: shortcutName,
            fullDiskAccessGranted: fullDiskAccessGranted,
            localSearchConfigured: localEnabled && (localMode == .spotlight || localFolderCount > 0),
            networkSourceNames: usable.map(\.displayName),
            networkLocations: usable.flatMap { $0.scopes.map(NASSourceRowModel.scopeDisplayName) })
    }

    public static let empty = OnboardingState(shortcutConfigured: false, shortcutName: "",
                                              fullDiskAccessGranted: false, localSearchConfigured: false,
                                              networkSourceNames: [], networkLocations: [])
}

public struct OnboardingSummaryLine: Equatable, Sendable {
    public let title: String
    public let value: String

    public let detail: String?
    public let done: Bool

    public init(title: String, value: String, detail: String? = nil, done: Bool) {
        self.title = title
        self.value = value
        self.detail = detail
        self.done = done
    }
}

public enum OnboardingProgress {

    public static func isSatisfied(_ step: OnboardingStep, in state: OnboardingState) -> Bool {
        switch step {
        case .welcome: return true
        case .shortcut: return state.shortcutConfigured
        case .tour: return true
        case .permissions: return state.fullDiskAccessGranted
        case .localScope: return state.localSearchConfigured
        case .network: return !state.networkSourceNames.isEmpty
        case .finish: return true
        }
    }

    public static func unfinished(_ state: OnboardingState) -> [OnboardingStep] {
        OnboardingStep.allCases.filter { step in
            step != .welcome && step != .finish && !isSatisfied(step, in: state)
        }
    }

    public static func unfinishedDescription(_ state: OnboardingState) -> String? {
        let steps = unfinished(state)
        guard !steps.isEmpty else { return nil }
        return "上次还没做完：" + steps.map(\.shortTitle).joined(separator: "、")
    }

    public static func resumeDetail(_ state: OnboardingState, lastStep: OnboardingStep?) -> String {
        if lastStep == .finish { return "上次看完了设置汇总，还没点「完成」。" }
        return unfinishedDescription(state) ?? "上次的设置有几步还没做完。"
    }

    public static func summary(_ state: OnboardingState) -> [OnboardingSummaryLine] {
        [
            OnboardingSummaryLine(title: "快捷键",
                                  value: state.shortcutConfigured ? state.shortcutName : "尚未设置",
                                  detail: state.shortcutConfigured ? nil : "仍可从菜单栏打开闪寻",
                                  done: state.shortcutConfigured),
            OnboardingSummaryLine(title: "本地搜索",
                                  value: state.localSearchConfigured ? "这台 Mac" : "尚未选择",
                                  detail: state.localSearchConfigured ? nil : "以后可以在设置里选择",
                                  done: state.localSearchConfigured),
            OnboardingSummaryLine(title: "权限",
                                  value: state.fullDiskAccessGranted ? "已开启" : "稍后开启",
                                  detail: state.fullDiskAccessGranted ? nil : "桌面、文稿等受保护位置可能搜不到",
                                  done: state.fullDiskAccessGranted),
            OnboardingSummaryLine(title: "网络存储",
                                  value: state.networkSourceNames.isEmpty
                                      ? "尚未添加" : state.networkSourceNames.joined(separator: "、"),
                                  detail: state.networkSourceNames.isEmpty
                                      ? "以后可以在设置里添加" : locationsText(state),
                                  done: !state.networkSourceNames.isEmpty)
        ]
    }

    private static func locationsText(_ state: OnboardingState) -> String? {
        let locations = state.networkLocations
        guard !locations.isEmpty else { return nil }
        let shown = locations.count > 3 ? Array(locations.prefix(3)) + ["…"] : locations
        return "搜索位置：" + shown.joined(separator: "、")
    }
}

public final class OnboardingStore {
    public enum Key {
        /// 所有引导状态的共同前缀；试用包据此只把引导进度落盘。
        public static let prefix = "ff2.onboarding."
        public static let completed = "ff2.onboarding.completed.v1"

        public static let lastStep = "ff2.onboarding.lastStep.v2"
        public static let lastStepV1 = "ff2.onboarding.lastStep.v1"
    }

    private let preferences: any ClientPreferences

    public init(preferences: any ClientPreferences) { self.preferences = preferences }

    public var completed: Bool { preferences.object(forKey: Key.completed) as? Bool ?? false }

    public var lastStep: OnboardingStep? {
        if let raw = preferences.object(forKey: Key.lastStep) as? Int {
            return OnboardingStep(rawValue: raw)
        }

        guard let old = preferences.object(forKey: Key.lastStepV1) as? Int else { return nil }
        let migrated: OnboardingStep?
        switch old {
        case 0: migrated = .welcome
        case 1: migrated = .shortcut
        case 2: migrated = .permissions
        case 3: migrated = .localScope
        case 4: migrated = .network
        case 5: migrated = .finish
        default: migrated = nil
        }
        if let migrated, migrated != .welcome {
            preferences.set(migrated.rawValue, forKey: Key.lastStep)
        }
        return migrated
    }

    public var shouldAutoPresent: Bool { !completed }

    public var resumePrompt: String? {
        guard !completed, lastStep != nil else { return nil }
        return "继续完成闪寻设置？"
    }

    public func rememberStep(_ step: OnboardingStep) {
        guard step != .welcome else {
            preferences.set(nil, forKey: Key.lastStep)
            return
        }
        preferences.set(step.rawValue, forKey: Key.lastStep)
    }

    public func markCompleted() {
        preferences.set(true, forKey: Key.completed)
        preferences.set(nil, forKey: Key.lastStep)
    }

    public func rerun() {
        preferences.set(false, forKey: Key.completed)
        preferences.set(nil, forKey: Key.lastStep)
    }
}

public enum OnboardingShortcutText {

    public static let conflict = "这个快捷键可能已被其他功能使用。请选择其他快捷键。"
}

public enum SearchHintGuide {
    public static let storageKey = "ff2.searchHints.shown.v1"

    public static let lines = ["↑ ↓ 选择", "Space 预览", "Return 打开", "⌘ Return 在 Finder 中显示"]

    public static func shouldShow(preferences: any ClientPreferences) -> Bool {
        !(preferences.object(forKey: storageKey) as? Bool ?? false)
    }

    public static func markShown(preferences: any ClientPreferences) {
        preferences.set(true, forKey: storageKey)
    }
}
