import AppKit
import SwiftUI
import Carbon
import FlashFindCore

extension Notification.Name {
    static let showFlashFind2 = Notification.Name("showFlashFind2")
    static let toggleFlashFind2 = Notification.Name("toggleFlashFind2")
    static let openFlashFindSettings = Notification.Name("openFlashFindSettings")
    static let closePreviewSettings = Notification.Name("closeFlashFindPreviewSettings")

    static let flashFindPanelHidden = Notification.Name("flashFindPanelHidden")

    static let focusFlashFindField = Notification.Name("flashFindFieldFocus")
}

enum SearchScope: String, CaseIterable, Identifiable {
    case all = "全部", local = "本机", nas = "NAS"
    var id: String { rawValue }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {

    private let credentialBackendInstalled: Void = {
        let plaintextSource: FileSecretStore? = AppIdentity.isTrial ? nil : FileSecretStore()
        CredentialStore.install(KeychainSecretStore(), plaintextSource: plaintextSource)
    }()
    let model: AppModel = {
        #if DEBUG

        if let launch = E2ELaunchMode.current {
            return AppModel(preferences: launch.preferences,
                            cacheDirectory: launch.cacheDirectory,
                            credentialAccessAllowed: false)
        }
        #endif
        if Bundle.main.object(forInfoDictionaryKey:"FlashFindAcceptanceRecording") as? String == "1" {
            let seed: [String: Any] = ["ff2.multiNAS.enabled": true, "ff2.localEnabled": true]
            // 试用包整体保持内存偏好（每次验收从干净状态开始），但引导完成状态和 NAS 来源必须落盘：
            // 引导若不落盘，每次退出重开都会被当成首次安装；NAS 来源若不落盘，主机/账号/记住密码
            // 会在退出时一起丢，用户看到的就是「登录信息全部丢了」。
            // 试用包的钥匙串服务由 bundle id 派生（com.flashfind.v2.trial.credentials），
            // 与正式版天然隔离，因此这里允许读取试用包自己的凭据，不会碰正式版钥匙串。
            let isTrialBundle = AppIdentity.isTrialBundleID(AppIdentity.currentBundleID)
            let preferences: any ClientPreferences = isTrialBundle
                ? TrialPreferences.make(memoryValues: seed,
                                        suiteName: AppIdentity.currentBundleID + ".onboarding")
                : InMemoryClientPreferences(values: seed)
            return AppModel(preferences: preferences,
                            cacheDirectory: Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("RuntimeData/legacy-cache-unused"),
                            credentialAccessAllowed: isTrialBundle)
        }
        return AppModel()
    }()
    private var searchPanel: SearchPanelController?
    private var previewDesktop: NSWindow?

    private let mcpAuthority = MCPAuthorityController()
    private let hotkeyRegistrar = GlobalHotKeyRegistrar()

    private var trialPresencePoller: TrialPresencePoller?
    private var systemPromptRecoveryTask: Task<Void, Never>?
    private var systemPromptFollowUpTask: Task<Void, Never>?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationDidFinishLaunching(_ notification: Notification) {

        QuitHoldController.shared.install()
        model.applyAppearance()

        CredentialStore.onInteractiveRead = { [weak self] in
            Task { @MainActor in
                bringPreferencesForwardAfterSystemPrompt()

                self?.model.replayAfterInteractiveRead()
            }
        }

        model.mcpAuthority = mcpAuthority
        mcpAuthority.start(model: model)
        #if DEBUG

        if E2ELaunchMode.current?.isHeadless == true { return }
        #endif
        if AppEnvironment.isPreview, ProcessInfo.processInfo.environment["FF_UI_DESKTOP"] == "1" {
            if let screen = NSScreen.main, let url = NSWorkspace.shared.desktopImageURL(for: screen), let image = NSImage(contentsOf: url) {
                let backdrop = NSWindow(contentRect: screen.visibleFrame, styleMask: .borderless, backing: .buffered, defer: false)
                backdrop.level = .floating
                backdrop.isReleasedWhenClosed = false
                backdrop.ignoresMouseEvents = true
                let imageView = NSImageView(frame: screen.visibleFrame)
                imageView.image = image
                imageView.imageScaling = .scaleAxesIndependently
                backdrop.contentView = imageView
                backdrop.orderFrontRegardless()
                previewDesktop = backdrop
            }
        }
        searchPanel = SearchPanelController(model: model)

        model.searchPanelVisibilityBeforeSystemPrompt = { [weak self] in
            guard let panel = self?.searchPanel else { return .unknown }
            return panel.isVisible ? .visible : .hidden
        }
        model.onSystemPromptFinished = { [weak self] before in
            Task { @MainActor in self?.recoverAfterSystemPrompt(before: before) }
        }

        // 系统授权弹窗（钥匙串密码 / 本地网络发现）会把焦点抢走；普通切应用不触发。
        NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, ScreenOverlayProbe.hasVisibleSystemPrompt() else { return }
                let before = self.model.searchPanelVisibilityBeforeSystemPrompt?() ?? .unknown
                self.pollSystemPromptRecovery(before: before)
            }
        }
        // 用户主动收起浮窗后，取消尚未执行的延迟回拉，避免窗口被重新拉起。
        NotificationCenter.default.addObserver(
            forName: .flashFindPanelHidden, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.systemPromptFollowUpTask?.cancel() }
        }

        if AppEnvironment.isPreview {

            if let raw = ProcessInfo.processInfo.environment["FF_UI_APPEARANCE"] {
                NSApplication.shared.appearance = NSAppearance(named: raw == "dark" ? .darkAqua : .aqua)
            }
            searchPanel?.show()

            let wizardPage = ProcessInfo.processInfo.environment["FF_UI_WIZARD_PAGE"]
            if ProcessInfo.processInfo.environment["FF_UI_WIZARD"] == "1" || wizardPage != nil {
                model.loadPreviewWizardDraftIfRequested()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    NASWizardWindow.shared.show(model: self.model)
                }
            }

            if ProcessInfo.processInfo.environment["FF_UI_SETTINGS"] == "1" {
                let raw = ProcessInfo.processInfo.environment["FF_UI_SETTINGS_PAGE"]
                let pane = raw.flatMap(SettingsPane.init(rawValue:)) ?? .search
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    SettingsWindow.shared.show(model: self.model, page: pane)
                }
            }
            if let seconds = ProcessInfo.processInfo.environment["FF_UI_LIFETIME"].flatMap(Double.init) {
                DispatchQueue.main.asyncAfter(deadline: .now() + min(120, max(5, seconds))) {
                    NotificationCenter.default.post(name: .closePreviewSettings, object: nil)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { NSApplication.shared.terminate(nil) }
                }
            }
            return
        }

        ProcessInfo.processInfo.disableAutomaticTermination(
            LastWindowClosePolicy.automaticTerminationDisabledReason)
        presentOnboardingOrSearch()
        hotkeyRegistrar.onPress = { [weak self] in
            guard let self else { return }

            switch HotkeyPressRouting.decide(isRecordingShortcut: model.isRecordingShortcut,
                                             onboardingVisible: OnboardingWindow.shared.isVisible
                                                || TourRunner.shared.isIsolatedRunning) {
            case .finishRecording:
                _ = model.applyGlobalShortcut(model.globalShortcut)
            case .suppressDuringOnboarding:

                break
            case .toggleSearchPanel:
                NotificationCenter.default.post(name: .toggleFlashFind2, object: nil)
            }
        }

        if !AppIdentity.isTrial {
            hotkeyRegistrar.shouldSuspend = { TrialHotkeyArbiter.isTrialRunning }
            let poller = TrialPresencePoller(
                sample: { TrialHotkeyArbiter.isTrialRunning },
                schedule: { interval, work in
                    DispatchQueue.main.asyncAfter(deadline: .now() + interval,
                                                  execute: DispatchWorkItem(block: work))
                },
                onChange: { [weak self] _ in
                    Task { @MainActor in self?.hotkeyRegistrar.refreshSuspension() }
                })
            trialPresencePoller = poller
            poller.start()
        }
        model.configureShortcutRegistrar { [weak self] spec in
            guard let self else { return "快捷键注册器不可用，请重新打开闪寻" }
            return self.hotkeyRegistrar.replace(with: spec)
        }

        hotkeyRegistrar.refreshSuspension()

        model.startNetworkRecoveryMonitor()

        Task { @MainActor in
            try? await Task.sleep(nanoseconds:
                UInt64(SystemPromptFocusPolicy.startupUnlockDelay * 1_000_000_000))
            self.model.unlockCredentialsAndReplay()
        }
    }

    /// 系统异步弹窗导致的失活：等弹窗消失后再把窗口拉回，最多等 30 秒。
    private func pollSystemPromptRecovery(before: SystemPromptFocusPolicy.VisibilityBeforePrompt) {
        systemPromptRecoveryTask?.cancel()
        systemPromptRecoveryTask = Task { @MainActor in
            let deadline = Date().addingTimeInterval(30)
            while !Task.isCancelled, ScreenOverlayProbe.hasVisibleSystemPrompt(), Date() < deadline {
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            guard !Task.isCancelled, !ScreenOverlayProbe.hasVisibleSystemPrompt() else { return }
            self.recoverAfterSystemPrompt(before: before)
        }
    }

    private func recoverAfterSystemPrompt(before: SystemPromptFocusPolicy.VisibilityBeforePrompt) {
        systemPromptFollowUpTask?.cancel()
        applySystemPromptRecovery(actionForSystemPrompt(before: before))

        systemPromptFollowUpTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            self.applySystemPromptRecovery(self.actionForSystemPrompt(before: before))
        }
    }

    private func actionForSystemPrompt(
        before: SystemPromptFocusPolicy.VisibilityBeforePrompt
    ) -> SystemPromptFocusPolicy.Recovery {
        SystemPromptFocusPolicy.recovery(
            visibilityBeforePrompt: before,
            isVisibleAfterPrompt: searchPanel?.isVisible ?? false,
            hasPreferencesWindow: !presentedPreferencesWindows().isEmpty,
            onboardingVisible: OnboardingWindow.shared.isVisible)
    }

    private func applySystemPromptRecovery(_ action: SystemPromptFocusPolicy.Recovery) {
        switch action {
        case .none:
            if !presentedPreferencesWindows().isEmpty {
                bringPreferencesForwardAfterSystemPrompt()
            } else if OnboardingWindow.shared.isVisible {

                NSApp.activate(ignoringOtherApps: true)
            }
        case .activateOnly:
            searchPanel?.bringForward(showIfHidden: false)
        case .showAndActivate:
            searchPanel?.bringForward(showIfHidden: true)
        }
    }

    private func presentOnboardingOrSearch() {

        switch StartupPresentation.decide(shouldAutoPresent: model.onboardingStore.shouldAutoPresent,
                                          hasResumePrompt: model.onboardingStore.resumePrompt != nil) {
        case .searchPanel:
            searchPanel?.show()
        case .onboarding:
            OnboardingWindow.shared.show(model: model)
        case .resumePrompt:
            presentResumePrompt()
        }
    }

    private func presentResumePrompt() {
        guard let prompt = model.onboardingStore.resumePrompt else {
            OnboardingWindow.shared.show(model: model)
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = prompt
        alert.informativeText = OnboardingProgress.resumeDetail(model.onboardingState,
                                                               lastStep: model.onboardingStore.lastStep)
        alert.addButton(withTitle: "继续")
        alert.addButton(withTitle: "稍后")
        if alert.runModal() == .alertFirstButtonReturn {
            OnboardingWindow.shared.show(model: model, startAt: model.onboardingStore.lastStep ?? .welcome)
        }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {

        restorePresentedPreferencesWindow()
        searchPanel?.show()
        return true
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        systemPromptRecoveryTask?.cancel()
        if searchPanel?.isKeyWindow == true { return }
        restorePresentedPreferencesWindow()
    }
    func applicationWillTerminate(_ notification: Notification) {
        systemPromptRecoveryTask?.cancel()
        systemPromptFollowUpTask?.cancel()
        trialPresencePoller?.stop()
        mcpAuthority.stop()
        previewDesktop?.orderOut(nil)
        model.closeSearchProviders();model.cancelShortcutRecording(); hotkeyRegistrar.stop()
    }
}

enum StatusIcon {

    static func searchFieldGlyph() -> NSImage {
        glyph(named: "ShanXunGlyph", height: BrandGlyphMetrics.searchFieldHeight)
    }

    static let menuBar: NSImage = glyph(named: "ShanXunMenuIcon",
                                        height: BrandGlyphMetrics.menuBarHeight)

    private static func glyph(named name: String, height: CGFloat) -> NSImage {
        let url = Bundle.main.url(forResource: name + "@2x", withExtension: "png")
            ?? Bundle.main.url(forResource: name, withExtension: "png")
        if let url, let image = NSImage(contentsOf: url) {
            image.isTemplate = true

            image.size = BrandGlyphMetrics.fittedSize(naturalWidth: image.size.width,
                                                      naturalHeight: image.size.height,
                                                      height: height)
            image.accessibilityDescription = "闪寻"
            return image
        }

        return NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "闪寻")!
    }
}

@main
struct FlashFind2App: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    var body: some Scene {
        MenuBarExtra {
            SearchMenuView(model: delegate.model)
        } label: {
            Image(nsImage: StatusIcon.menuBar)
        }
    }
}

private struct SearchMenuView: View {
    @ObservedObject var model: AppModel
    var body: some View {
        Button("打开闪寻") { NotificationCenter.default.post(name: .showFlashFind2, object: nil) }
        if !model.nasSources.isEmpty {
            Divider()

            ForEach(model.nasSources.filter { $0.enabled }) { source in
                let ready = model.nativeProviders[source.id]?.ready ?? false
                Label(source.displayName, systemImage: ready ? "checkmark.circle" : "circle.dashed")
                    .help(ready ? "可以搜索" : model.sourceStatus(source.id).message)
            }
        }
        Divider()
        Button("设置…") { model.openSettingsWindow() }
            .keyboardShortcut(",", modifiers: .command)

        Button("导览与设置向导…") { model.presentGuideOrSetup() }
        Divider()

        Button("关于闪寻") { AboutPanel.show() }
        Button("退出闪寻") { NSApplication.shared.terminate(nil) }
    }
}

enum AboutPanel {
    static func show() {

        let version = AppVersion.shortVersion

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let credits = NSAttributedString(
            string: "快速搜索这台 Mac 和网络存储中的文件。",
            attributes: [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                         .foregroundColor: NSColor.secondaryLabelColor,
                         .paragraphStyle: paragraph])

        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "闪寻",
            .applicationVersion: version,

            .version: "",
            .credits: credits,
        ])
    }
}
