import AppKit
import SwiftUI
import Combine
import FlashFindCore

@MainActor
final class AppModel: ObservableObject {
    private var changeForwarder: ChangeForwarder?
    private let shortcuts: ShortcutController
    var globalShortcut: GlobalShortcutSpec { shortcuts.spec }
    var shortcutStatus: String { shortcuts.status }
    var shortcutAvailable: Bool { shortcuts.available }
    var isRecordingShortcut: Bool { shortcuts.isRecording }
    var shortcutRegistrationRefused: Bool { shortcuts.registrationRefused }

    let resultActions = ResultActionController()
    typealias OpenFailure = ResultActionController.Failure
    var openFailure: OpenFailure? {
        get { resultActions.failure }
        set { resultActions.failure = newValue }
    }
    @Published var query = ""
    @Published var results: [SearchResult] = []
    @Published var matchedResultCount = 0
    var resultWindow = SearchResultWindow()
    @Published var selected: String?
    @Published var searchFailure: String?
    @Published var searchWarnings: [String] = []
    @Published var resultsAreCurrent = false
    @Published var searching = false
    @Published var status = ""
    @Published var remoteSearchPending = false
    @Published var enabled = true
    var masterSwitchIsExplicit = false
    @Published var scope: SearchScope = .all
    @Published var tokenBar: SearchTokenBar = .empty
    @Published private(set) var quickPick = SearchQuickPickSettings.empty
    let localSources: LocalSourceController
    private let appearance: AppearanceController
    let aiAccess: AIAccessController
    weak var mcpAuthority: MCPAuthorityController?
    var appearanceChoice: AppearanceChoice {
        get { appearance.choice }
        set { appearance.set(newValue) }
    }
    func applyAppearance() { appearance.apply() }
    var localEnabled: Bool {
        get { localSources.localEnabled }
        set { localSources.localEnabled = newValue }
    }
    var localFolders: [URL] { localSources.localFolders }
    var localSearchMode: LocalSearchMode { localSources.localSearchMode }
    var localSearchAvailabilityMessage: String { localSources.localSearchAvailabilityMessage }
    let preferences: any ClientPreferences
    let onboardingStore: OnboardingStore
    let credentialAccessAllowed: Bool
    let fixtureMode: Bool
    let cacheRoot: URL
    var searchTask: Task<Void, Never>?
    var spotlight: SpotlightProvider?
    let localProvider = LocalSearchProvider()
    let appProvider = AppSearchProvider()
    var providerCoordinator: SearchCoordinator?
    @Published var nativeSearchTimeoutSeconds = 60
    @Published private(set) var showExperimentalSources = false
    var selectableVendors: [NASSourceConfig.Vendor] {
        ExperimentalSources.vendors(includingExperimental: showExperimentalSources)
    }
    @Published var searchHistory = SearchHistory()
    @Published var includeContentSearch = false
    var tourDemoActive = false
    @Published var tourDemoQuery = ""
    var tokenBarBeforeTour: SearchTokenBar = .empty
    var effectiveTourQuery: String { tourDemoActive ? tourDemoQuery : query }
    var commitFieldPosition: (() -> Void)?

    func setShowExperimentalSources(_ value: Bool) {
        guard !AppEnvironment.isPreview || fixtureMode else { status = "UI 预览不修改真实设置"; return }
        showExperimentalSources = value
        preferences.set(value, forKey: ExperimentalSources.storageKey)
    }

    @Published var updateOutcome: UpdateCheck.Outcome?
    @Published var updateChecking = false

    @Published var launchAtLogin = LaunchAtLogin.isEnabled
    @Published var launchAtLoginMessage: String?

    let nasConnectionManager = NASConnectionManager()
    let diagnostics = NASDiagnosticsController()
    @Published var nativeNASStatus = "尚未添加 NAS"
    let wizard: NASSourceWizardController
    let mountService = SMBMountService()
    let connectIntent = SourceConnectIntent()
    var connectTasks: [String: Task<Void, Never>] = [:]

    var networkPathMonitor: Any?
    var networkRecoveryQueue: DispatchQueue?
    var networkWasSatisfied: Bool?
    var lastRecoveryReplayAt: Date?

    var nextQueryChangeIsImmediate = false
    var searchPanelVisibilityBeforeSystemPrompt: (() -> SystemPromptFocusPolicy.VisibilityBeforePrompt)?
    var onSystemPromptFinished: ((SystemPromptFocusPolicy.VisibilityBeforePrompt) -> Void)?

    func openSettingsWindow() {
        NSApp.activate(ignoringOtherApps: true)
        SettingsWindow.shared.show(model: self, page: .search)
    }

    func closeSearchProviders() {
        stopNetworkRecoveryMonitor()
        providerCoordinator?.cancel()
        wizard.discardPendingProvider()
        sharedBridge?.shutdown()
    }

    var queryID = UUID()
    var hiddenAt: Date?
    var hidePanel: (() -> Void)?
    var showPanel: (() -> Void)?
    @Published var resultsWindowIsKey = false
    var hasSearchContent: Bool {
        SearchModuleLayout.showsContentModule(hasQuery: !keywordIsEmpty,
                                              hasOpenFailure: openFailure != nil)
    }
    var contextRevision: UInt64 = 0
    var displayedRevision: UInt64?
    var displayedQuery = ""
    var displayedScope: SearchScope = .all
    var displayedTokenBar: SearchTokenBar = .empty
    var canUseDisplayedResults: Bool {
        resultsAreCurrent && displayedRevision == contextRevision
            && displayedQuery == effectiveTourQuery
            && displayedScope == scope && displayedTokenBar == tokenBar
    }
    var hasSelectedNASSource: Bool { enabled && hasUsableNativeSource }
    var nasSearchAvailabilityMessage: String {
        if nasSources.isEmpty {
            return "还没有添加 NAS。到「搜索来源」里添加一台，就可以连它上面的文件一起搜。"
        }
        if nasSources.allSatisfy({ !$0.isConnectConfigured }) {
            return "请先填写 NAS 的地址和账号。"
        }
        if nasSources.allSatisfy({ !$0.enabled }) {
            return "NAS 搜索来源已全部关闭，可在「搜索来源」里重新启用。"
        }
        if nasSourceStatus.values.contains(where: { $0.health == .connecting }) {
            return "正在连接 NAS，本地搜索结果不受影响。"
        }
        if nasSources.contains(where: { $0.enabled && $0.isConnectConfigured && $0.scopes.isEmpty }) {
            return "请为已添加的 NAS 选择搜索位置。"
        }
        if !hasUsableNativeSource {
            if nasSources.contains(where: { $0.enabled && $0.isConnectConfigured }) {
                return "还没有连上的 NAS。请在「搜索来源」里点「重新连接」。"
            }
            return "还没有可搜索的 NAS。"
        }
        return "请启用已配置的 NAS 搜索来源"
    }
    var searchStatusMessage: String { searchWarnings.isEmpty ? status : searchWarnings.joined(separator: "；") }

    init(preferences: (any ClientPreferences)? = nil, cacheDirectory: URL? = nil, credentialAccessAllowed: Bool = true,
         ) {
        fixtureMode = AppEnvironment.isPreview && ProcessInfo.processInfo.environment["FF_UI_INTERACTIVE"] == "1"
        self.preferences = fixtureMode ? InMemoryClientPreferences() : (preferences ?? AppEnvironment.defaults)
        quickPick = SearchQuickPickSettings.load(from: self.preferences)
        searchHistory = SearchHistory.load(from: self.preferences)
        includeContentSearch = ContentSearchPreference.load(from: self.preferences)
        self.credentialAccessAllowed = credentialAccessAllowed && !AppEnvironment.isPreview
        wizard = NASSourceWizardController(preferences: self.preferences)
        localSources = LocalSourceController(preferences: self.preferences,
                                             isPreview: AppEnvironment.isPreview, fixtureMode: fixtureMode)
        appearance = AppearanceController(preferences: self.preferences,
                                          isPreview: AppEnvironment.isPreview, fixtureMode: fixtureMode)
        aiAccess = AIAccessController(preferences: self.preferences,
                                      isPreview: AppEnvironment.isPreview, fixtureMode: fixtureMode)
        cacheRoot = cacheDirectory ?? (AppEnvironment.isPreview ? AppEnvironment.previewRoot : FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/FlashFind2"))
        shortcuts = ShortcutController(preferences: self.preferences)
        onboardingStore = OnboardingStore(preferences: self.preferences)
        changeForwarder = ChangeForwarder { [weak self] in self?.objectWillChange.send() }
        changeForwarder?.forward(shortcuts)
        wizard.otpPrompter = { [weak self] name, failure in
            self?.promptForOTP(sourceName: name, failure: failure)
        }
        resultActions.resolveRow = { [weak self] row in self?.currentResult(row) }
        resultActions.preferredOpenTarget = { [weak self] row in
            guard let self else { throw FlashFindError.message("已退出") }
            return try await self.preferredOpenTarget(row)
        }
        resultActions.fileURL = { [weak self] row in
            guard let self else { throw FlashFindError.message("已退出") }
            return try await self.fileURL(row)
        }
        resultActions.fileURLWithoutMounting = { [weak self] row in
            guard let self else { throw FlashFindError.message("已退出") }
            return try self.fileURLWithoutMounting(row)
        }
        resultActions.downloadToTemp = { [weak self] row in
            guard let self else { throw FlashFindError.message("已退出") }
            guard let sourceID = row.sourceID,
                  let provider = self.nativeProviders.values.first(where: { $0.source.id == sourceID }) else {
                throw FlashFindError.message("此结果来自已下线的搜索来源，无法下载")
            }
            let hasLocalPath = (try? self.fileURLWithoutMounting(row)) != nil
            switch ResultDownloadRouting.route(for: row, vendor: provider.config.vendor,
                                               hasLocalPath: hasLocalPath) {
            case .deviceDownload:
                return try await NASSearchProvider.downloadRowToTemp(row, bridge: provider.bridge,
                                                                     sourceID: provider.source.id)
            case .localCopy:
                let local = try await self.fileURL(row)
                return try LocalMirror.copyToTemporaryDirectory(local)
            case .unsupported(let message):
                throw FlashFindError.message(message)
            }
        }
        resultActions.onStatus = { [weak self] text in self?.status = text }
        resultActions.onWebFallback = { [weak self] row in
            guard let self else { return }
            let provider = row.sourceID.flatMap { id in
                self.nativeProviders.values.first { $0.source.id == id }
            }
            let mounts = (try? SMBMountCandidate.discover()) ?? []
            let smbShare: String? = {
                if case .smbLocation(let url) = row.openTarget { return url.pathComponents.dropFirst().first }
                return nil
            }()
            let overlap = smbShare.map { share in mounts.contains { $0.shareName == share } } ?? false
            let hostMatch = provider.map { p in
                mounts.contains { $0.host.caseInsensitiveCompare(p.config.hostName) == .orderedSame }
            } ?? false
            let pathSegments = Set(row.path.split(separator: "/").map(String.init))
            let nameInPath = mounts.contains { pathSegments.contains($0.shareName) }
            let deviceShareCount: Any = {
                guard let count = provider?.deviceSmbShareCount else { return NSNull() }
                return count
            }()
            self.diagnostics.append([
                "at": ISO8601DateFormatter().string(from: Date()),
                "event": "openFallback",
                "sourceID": row.sourceID ?? "",
                "vendor": provider?.config.vendor.rawValue ?? "unknown",
                "rowHasSMBTarget": !row.hasWebOpenTarget,
                "rowTarget": smbShare != nil ? "smb" : (row.hasWebOpenTarget ? "web" : "none"),
                "smbMountSharesOverlapSource": overlap,
                "smbMountHostMatchesSource": hostMatch,
                "smbMountShareNameInPath": nameInPath,
                "deviceAccountKnown": provider?.deviceAccount != nil,
                "deviceSmbShareCount": deviceShareCount,
                "smbMountCount": mounts.count,
            ])
        }
        resultActions.onHidePanel = { [weak self] in self?.hideSearch() }
        changeForwarder?.forward(resultActions)
        localSources.onStatus = { [weak self] text in self?.status = text }
        localSources.onSearchReset = { [weak self] in self?.invalidate(); self?.changedQuery() }
        changeForwarder?.forward(localSources)
        localSources.loadFromPreferences()
        appearance.onStatus = { [weak self] text in self?.status = text }
        changeForwarder?.forward(appearance)
        appearance.loadFromPreferences()
        changeForwarder?.forward(aiAccess)
        aiAccess.load()
        wizard.makeBridge = { [weak self] in self?.sharedBridge }
        wizard.resolveMountService = { [weak self] in self?.mountService ?? SMBMountService() }
        wizard.queryBudgetSeconds = { [weak self] in self?.nativeSearchTimeoutSeconds ?? 60 }
        wizard.ensureCoordinator = { [weak self] in self?.ensureProviderCoordinator() }
        wizard.rebuildProviders = { [weak self] in self?.rebuildNativeProviders() }
        wizard.onInvalidate = { [weak self] in self?.invalidate() }
        wizard.onSearch = { [weak self] in self?.changedQuery() }
        wizard.attachAutoReconnect = { [weak self] provider in self?.attachAutoReconnect(provider) }
        wizard.resetCore = { [weak self] sourceID in
            await self?.nasConnectionManager.resetCoreSource(sourceID)
        }
        wizard.installProvider = { [weak self] provider in self?.nasConnectionManager.install(provider) }
        wizard.ensureNASSearchEnabled = { [weak self] in self?.ensureNASSearchEnabled() }
        wizard.connectIntent = self.connectIntent
        changeForwarder?.forward(wizard)
        if AppEnvironment.isPreview {
            enabled = false; localSources.applyPreviewBaseline()
            if fixtureMode {
                enabled = true; localSources.applyFixtureBaseline()
            }
            query = ProcessInfo.processInfo.environment["FF_UI_QUERY"] ?? ""
            changedQuery()
            #if DEBUG
            applyPreviewSampleResultsIfRequested()
            #endif
            return
        }
        let defaults = self.preferences
        let storedMaster = defaults.object(forKey: NASMasterSwitch.storageKey) as? Bool
        let legacyMaster = defaults.object(forKey: NASMasterSwitch.legacyKey) as? Bool
        masterSwitchIsExplicit = storedMaster != nil || legacyMaster != nil
        enabled = NASMasterSwitch.resolve(stored: storedMaster, legacy: legacyMaster)
        showExperimentalSources = ExperimentalSources.resolve(
            stored: defaults.object(forKey: ExperimentalSources.storageKey) as? Bool)
        loadNativeSources()
        ensureProviderCoordinator()
        autoConnectSavedSources()
    }

    #if DEBUG
    func applyPreviewSampleResultsIfRequested() {
        guard AppEnvironment.isPreview,
              let raw = ProcessInfo.processInfo.environment["FF_UI_SAMPLE_RESULTS"],
              let count = Int(raw), count > 0 else { return }
        let names = ["季度报告-2026Q3.pdf", "项目周报-第43周.docx", "设计规范-玻璃材质.md",
                     "发布会演讲稿.txt", "财务汇总-2026.xlsx", "客户访谈记录-10月.pdf",
                     "架构评审纪要.md", "年度预算草案.numbers"]
        let dirs = ["/Users/Shared/团队文档/2026", "/Users/Shared/项目/闪寻", "/Users/Shared/会议"]
        let now = Date()
        setFixtureResults((0..<min(count, names.count)).map { index in
            let name = names[index]
            let directory = dirs[index % dirs.count]
            let path = directory + "/" + name
            var row = SearchResult(id: "sample-\(index)", name: name, relativePath: path,
                                   sourceID: nil, sourceName: "此 Mac", kind: "file",
                                   size: Int64(1024 * (index + 3)),
                                   localURL: URL(fileURLWithPath: path),
                                   rank: index)
            row.modifiedDate = now.addingTimeInterval(-86_400 * Double(index))
            row.score = SearchRanking.score(name: name, path: path, query: query,
                                            modified: row.modifiedDate, now: now).score
            return row
        })
        markFixtureResultsCurrent()
    }

    func applyPreviewDemoResultsIfRequested() {
        guard AppEnvironment.isPreview,
              ProcessInfo.processInfo.environment["FF_UI_DEMO"] == "1" else { return }
        setPreviewDemoResults(AppEnvironment.demoRows)
    }

    private func markFixtureResultsCurrent() {
        resultsAreCurrent = true
        searchWarnings = []
        status = ""
        displayedRevision = contextRevision
        displayedQuery = query
        displayedScope = scope
        displayedTokenBar = tokenBar
    }

    private func setPreviewDemoResults(_ rows: [AppEnvironment.DemoRow]) {
        let specs = AppEnvironment.demoSourceSpecs
        let now = Date()
        setFixtureResults(rows.enumerated().map { index, row in
            let spec = specs[row.source]
            var result = SearchResult(id: "demo-\(index)-\(row.name)", name: row.name, relativePath: row.path,
                                      sourceID: spec.id, sourceName: spec.name, kind: "file",
                                      size: row.bytes, localURL: nil, rank: 2)
            result.modifiedDate = now.addingTimeInterval(-86_400 * Double(row.daysAgo))
            result.score = SearchRanking.score(name: row.name, path: row.path, query: query,
                                               modified: result.modifiedDate, now: now).score
            return result
        })
        markFixtureResultsCurrent()
    }

    func trimPreviewDemoResultsForPinningIfRequested() {
        guard AppEnvironment.isPreview,
              ProcessInfo.processInfo.environment["FF_UI_DEMO"] == "1",
              ProcessInfo.processInfo.environment["FF_UI_DEMO_SECOND"] != nil else { return }
        setPreviewDemoResults(Array(AppEnvironment.demoRows.prefix(3)))
    }

    func applyPreviewDemoSecondQueryIfRequested() {
        guard AppEnvironment.isPreview,
              ProcessInfo.processInfo.environment["FF_UI_DEMO"] == "1",
              let second = ProcessInfo.processInfo.environment["FF_UI_DEMO_SECOND"],
              !second.isEmpty else { return }
        query = second
        changedQuery()
    }

    func applyPreviewDemoSecondResultsOnly() {
        guard AppEnvironment.isPreview,
              ProcessInfo.processInfo.environment["FF_UI_DEMO"] == "1",
              ProcessInfo.processInfo.environment["FF_UI_DEMO_SECOND"] != nil else { return }
        setPreviewDemoResults(AppEnvironment.demoSecondRows)
    }

    func applyPreviewTruncatedResultsIfRequested() {
        guard AppEnvironment.isPreview,
              ProcessInfo.processInfo.environment["FF_UI_TRUNCATED"] == "1" else { return }
        let now = Date()
        let total = SearchResultLimit.perSearch + 40
        setFixtureResults((0..<total).map { index in
            let name = "项目资料-\(String(format: "%03d", index)).pdf"
            let path = "/Users/Shared/项目/\(name)"
            var row = SearchResult(id: "trunc-\(index)", name: name, relativePath: path,
                                   sourceID: nil, sourceName: "此 Mac", kind: "file",
                                   size: 2048 + Int64(index), localURL: nil, rank: 2)
            row.modifiedDate = now.addingTimeInterval(-86_400 * Double(index))
            row.score = SearchRanking.score(name: name, path: path, query: query,
                                            modified: row.modifiedDate, now: now).score
            return row
        })
        markFixtureResultsCurrent()
    }

    func applyPreviewEmptyResultsIfRequested() {
        guard AppEnvironment.isPreview,
              ProcessInfo.processInfo.environment["FF_UI_EMPTY_RESULTS"] == "1" else { return }
        clearResultsForPreviewScreenshot()
    }

    func clearResultsForPreviewScreenshot() {
        clearResults()
        markFixtureResultsCurrent()
    }
    #endif

    func configureShortcutRegistrar(_ register: @escaping (GlobalShortcutSpec) -> String?) {
        shortcuts.configureRegistrar(register)
    }
    @discardableResult
    func applyGlobalShortcut(_ spec: GlobalShortcutSpec) -> Bool { shortcuts.apply(spec) }
    @discardableResult
    func resetGlobalShortcut() -> Bool { shortcuts.reset() }
    func beginShortcutRecording() { shortcuts.beginRecording() }
    func cancelShortcutRecording() { shortcuts.cancelRecording() }

    @Published var searchHintsVisible = false
}
