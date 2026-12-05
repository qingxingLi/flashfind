import AppKit
import FlashFindCore

@MainActor
final class LocalSourceController: ObservableObject {
    @Published var localEnabled = true
    @Published var localFolders: [URL] = []
    @Published var localSearchMode: LocalSearchMode = .spotlight
    @Published var localSearchAvailabilityMessage = ""

    private let preferences: any ClientPreferences
    private let isPreview: Bool
    private let fixtureMode: Bool

    init(preferences: any ClientPreferences, isPreview: Bool, fixtureMode: Bool) {
        self.preferences = preferences
        self.isPreview = isPreview
        self.fixtureMode = fixtureMode
    }

    var onStatus: (String) -> Void = { _ in }
    var onSearchReset: () -> Void = {}

    func loadFromPreferences() {
        localEnabled = preferences.object(forKey: "ff2.localEnabled") as? Bool ?? true
        localFolders = (preferences.stringArray(forKey: "ff2.localFolders") ?? []).map { URL(fileURLWithPath: $0) }
        localSearchMode = LocalSearchMode(rawValue: preferences.string(forKey: "ff2.localSearchMode") ?? "") ?? .spotlight
    }

    func applyPreviewBaseline() { localEnabled = true; localFolders = [] }

    func applyFixtureBaseline() {
        localEnabled = false
        localSearchAvailabilityMessage = "UI 样例：Spotlight 已关闭，可明确选择文件夹模式"
    }

    func refreshLocalSearchAvailability() {
        let context: LocalSearchText.Context = isPreview ? (fixtureMode ? .previewFixture : .preview) : .live
        if let text = LocalSearchText.availability(mode: localSearchMode, folderCount: localFolders.count, context: context) {
            localSearchAvailabilityMessage = text
            return
        }
        guard !isPreview else { return }
        localSearchAvailabilityMessage = ""
        guard localSearchMode == .spotlight else { return }
        Task {
            let report = await SpotlightAvailability.inspect()
            guard localSearchMode == .spotlight else { return }
            localSearchAvailabilityMessage = report.attentionMessage ?? ""
        }
    }

    func setLocalSearchMode(_ mode: LocalSearchMode) {
        guard !isPreview || fixtureMode else { onStatus("UI 预览不修改真实搜索模式"); return }
        localSearchMode = mode
        preferences.set(mode.rawValue, forKey: "ff2.localSearchMode")
        preferences.set(localEnabled, forKey: "ff2.localEnabled")
        refreshLocalSearchAvailability()
        onSearchReset()
    }

    func localSettingsChanged() {
        guard !isPreview || fixtureMode else { return }
        preferences.set(localEnabled, forKey: "ff2.localEnabled")
        preferences.set(localFolders.map(\.path), forKey: "ff2.localFolders")
        refreshLocalSearchAvailability()
        onSearchReset()
    }

    func removeLocalFolder(_ folder: URL) {
        localFolders.removeAll { $0 == folder }
        localSettingsChanged()
    }

    func addLocalFolder() {
        if fixtureMode {
            localFolders.append(AppEnvironment.previewRoot.appendingPathComponent("SelectedFixtureFolder"))
            localSettingsChanged()
            onStatus("UI 样例：已选择虚构文件夹，不访问真实目录")
            return
        }
        guard !isPreview else { return }
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            guard (try? url.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) == true else {
                onStatus("网络目录请在 NAS 设置中添加")
                continue
            }
            if !localFolders.contains(url) { localFolders.append(url) }
        }
        localSettingsChanged()
    }

}
