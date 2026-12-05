import AppKit
import SwiftUI
import Combine
import FlashFindCore
import Network
import WebKit

extension AppModel {
    func resetCoreSource(_ sourceID: String) async {
        await nasConnectionManager.resetCoreSource(sourceID)
    }
    func setSourceStatus(_ id: String, _ mutate: (inout NASSourceStatus) -> Void) {
        wizard.setSourceStatus(id, mutate)
    }

    func sourceStatus(_ id: String) -> NASSourceStatus { nasSourceStatus[id] ?? NASSourceStatus() }

    var deviceEvidence: [String: DeviceReachability.Evidence] { wizard.deviceEvidence }

    func sourceRow(_ id: String) -> NASSourceRowModel? {
        guard let source = nasSources.first(where: { $0.id == id }) else { return nil }
        return NASSourceRowModel.make(config: source, status: sourceStatus(id),
                                      ready: nativeProviders[id]?.ready == true,
                                      evidence: wizard.deviceEvidence[id] ?? .unknown)
    }

    func probeDevicePresence() {
        let candidates = nasSources.filter { source in
            let ready = nativeProviders[source.id]?.ready == true
            return DevicePresenceProbe.shared.shouldProbe(config: source, ready: ready)
        }
        guard !candidates.isEmpty else { return }
        Task { [weak self] in
            await withTaskGroup(of: (String, DeviceReachability.Evidence).self) { group in
                for source in candidates {
                    group.addTask {
                        let evidence = await DevicePresenceProbe.shared.probe(config: source)
                        return (source.id, evidence)
                    }
                }
                for await (id, evidence) in group {
                    guard let self else { continue }
                    var snapshot = self.wizard.deviceEvidence
                    snapshot[id] = evidence
                    self.wizard.deviceEvidence = snapshot
                }
            }
        }
    }

    func runSourceAction(_ id: String, _ action: NASSourceRequiredAction) {
        switch action {
        case .retry:
            reconnectSource(id)
        case .login:
            reconnectSource(id)
        case .continueSetup:
            editSource(id)
            NASWizardWindow.shared.show(model: self)
        }
    }

    var diagnosticsFileURL: URL? {
        guard let base = bridgeStateDirectory else { return nil }
        let url = base.deletingLastPathComponent()
            .appendingPathComponent("diagnostics/nas-search-events.jsonl")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func runConnectionDiagnostics() {
        refreshStatuses()
        probeDevicePresence()
        guard !AppEnvironment.isPreview || fixtureMode else { return }
        for source in nasSources where source.enabled && source.isConnectConfigured && source.rememberPassword {
            reconnectUsingStoredCredential(source.id)
        }
    }

    func exportDiagnostics() {
        guard let source = diagnosticsFileURL else {
            status = "还没有可导出的诊断记录（本机未产生过 NAS 搜索事件）"
            return
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "闪寻诊断-" + ISO8601DateFormatter().string(from: Date()).prefix(10) + ".jsonl"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        do {
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.copyItem(at: source, to: destination)
            status = "诊断已导出到 " + destination.path
        } catch {
            status = "导出诊断失败：" + error.localizedDescription
        }
    }
    var readyNativeSourceCount: Int {
        nasSources.filter { $0.enabled && (nativeProviders[$0.id]?.ready ?? false) }.count
    }
    var hasUsableNativeSource: Bool { readyNativeSourceCount > 0 }

    func refreshStatuses() {
        for source in nasSources {
            let provider = nativeProviders[source.id]
            let connected = provider?.ready ?? false
            let message: String
            let health: NASSourceHealth
            let required: NASSourceRequiredAction?
            if !source.enabled {
                health = .unconfigured; message = "已关闭"; required = nil
            } else if !source.hasEffectivePort {
                health = .unconfigured; message = "请补填端口"; required = .continueSetup
            } else if !source.isConnectConfigured {
                health = .unconfigured; message = "请填写地址与账号"; required = .continueSetup
            } else if !source.scopes.isEmpty {
                health = connected ? .ready : .offline
                let names = source.scopes.map(NASScopeLabel.text(for:)).joined(separator: "、")
                message = connected ? "已连接，搜索位置：\(names)" : "已保存，尚未连接"
                required = connected ? nil : .retry
            } else {
                health = connected ? .ready : .unconfigured
                message = connected ? "已连接，请选择搜索位置" : "已保存，请选择搜索位置"
                required = .continueSetup
            }
            let scope = (provider?.config.scopes ?? source.scopes)
                .map(NASScopeLabel.text(for:)).joined(separator: "、")
            setSourceStatus(source.id) {
                $0.health = health
                $0.message = message
                $0.requiredAction = required
                $0.selectedScope = scope
            }
        }
    }

    func reconnectSource(_ id: String) {
        guard let source = nasSources.first(where: { $0.id == id }) else { return }

        let stored = SystemPromptGuard.shared.around {
            SecureStorage.read(account: source.credentialAccount,
                               identity: source.credentialIdentity, allowInteraction: true) ?? ""
        }

        let status = sourceStatus(id)
        switch OTPEntryPlan.decide(needsOTP: status.needsOTP,
                                   hasStoredPassword: !stored.isEmpty,
                                   otpWasRejected: status.otpRejected) {
        case .openPasswordWizard(let reason):
            setSourceStatus(id) { $0.health = .needsAttention; $0.message = reason; $0.requiredAction = .login; $0.needsOTP = true }
            openReconnectWizard(id, reason: reason)
            return
        case .prompt(let failure):
            guard let otp = promptForOTP(sourceName: source.displayName, failure: failure) else {
                setSourceStatus(id) {
                    $0.health = .needsAttention
                    $0.message = ConnectionFailureText.otpRetryHint(buttonTitle: "登录")
                    $0.requiredAction = .login
                    $0.needsOTP = true
                }
                return
            }
            reconnectUsingStoredCredential(id, otp: otp, interactiveOTP: true)
            return
        case .reconnectWithoutCode:
            break
        }

        switch ReconnectEntryState.route(rememberPassword: source.rememberPassword,
                                         hasStoredCredential: !stored.isEmpty) {
        case .storedCredential:
            reconnectUsingStoredCredential(id, otp: nil, interactiveOTP: true)
        case .askForPassword(let reason):
            setSourceStatus(id) { $0.health = .needsAttention; $0.message = reason; $0.requiredAction = .login }
            openReconnectWizard(id, reason: reason)
        }
    }

    @discardableResult
    func reconnectUsingStoredCredential(_ id: String, otp: String? = nil,
                                        interactiveOTP: Bool = false) -> Bool {
        guard let source = nasSources.first(where: { $0.id == id }) else { return false }
        guard source.rememberPassword else {
            setSourceStatus(id) { $0.health = .needsAttention; $0.message = ReconnectEntryState.notRememberedReason; $0.requiredAction = .login }
            return false
        }
        let secret = SystemPromptGuard.shared.around {
            SecureStorage.read(account: source.credentialAccount,
                               identity: source.credentialIdentity, allowInteraction: true)
        }
        guard let secret, !secret.isEmpty else {
            setSourceStatus(id) { $0.health = .needsAttention; $0.message = CredentialStore.currentProblem?.summary ?? ReconnectEntryState.missingStoredReason; $0.requiredAction = .login }
            return false
        }
        let message = otp == nil ? "正在用已保存的密码连接…" : "正在用已保存的密码和动态码连接…"
        setSourceStatus(id) { $0.health = .connecting; $0.message = message; $0.requiredAction = nil }
        let credential = PendingCredential(password: secret, otp: otp)
        startQuietConnect(config: source, credential: credential, interactiveOTP: interactiveOTP)
        return true
    }

    func promptForOTP(sourceName: String, failure: OTPFailure? = nil) -> String? {
        let alert = NSAlert()
        alert.messageText = ConnectionFailureText.otpDialogTitle(for: failure)
        alert.informativeText = ConnectionFailureText.otpPromptText(sourceName: sourceName, failure: failure)
        alert.alertStyle = ConnectionFailureText.otpAlertIsWarning(failure: failure) ? .warning : .informational
        alert.addButton(withTitle: "连接")
        alert.addButton(withTitle: "取消")

        let textField = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        textField.placeholderString = "6 位数字"
        textField.alignment = .center
        alert.accessoryView = textField

        DispatchQueue.main.async { alert.window.makeFirstResponder(textField) }

        NSApp.activate(ignoringOtherApps: true)

        let response = alert.runModal()
        guard response == .alertFirstButtonReturn else { return nil }
        let otp = textField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return otp.isEmpty ? nil : otp
    }

    func promptForAuthorizeCode(sourceName: String, url: URL,
                                validFor: TimeInterval, rejected: Bool,
                                scopes: [NASAuthorizationScope],
                                reauthorize: @escaping ([String]) async throws -> URL) async -> String? {
        let required = scopes.filter { $0.required }
        let optional = scopes.filter { !$0.required }
        let alert = NSAlert()
        alert.messageText = rejected
            ? ConnectionFailureText.authorizeRejectedTitle
            : ConnectionFailureText.authorizeDialogTitle
        alert.informativeText = ConnectionFailureText.authorizationPromptText(
            sourceName: sourceName, url: url, validFor: validFor, rejected: rejected)
        alert.alertStyle = rejected ? .warning : .informational
        alert.addButton(withTitle: "连接")
        alert.addButton(withTitle: "取消")

        let layout = AuthorizeAccessoryLayout.frames(requiredCount: required.count,
                                                     optionalCount: optional.count)
        let container = NSView(frame: NSRect(origin: .zero, size: layout.containerSize))
        if let noteRect = layout.note {
            let note = NSTextField(labelWithString:
                "闪寻只需要：\n" + required.map { "· \($0.label)" }.joined(separator: "\n"))
            note.font = NSFont.systemFont(ofSize: AuthorizeAccessoryLayout.labelFontSize)
            note.frame = noteRect
            container.addSubview(note)
        }
        var optionalBoxes: [(button: NSButton, id: String)] = []
        for (index, item) in optional.enumerated() {
            let box = NSButton(checkboxWithTitle: item.label, target: nil, action: nil)
            box.font = NSFont.systemFont(ofSize: AuthorizeAccessoryLayout.labelFontSize)
            box.state = .off
            box.frame = layout.optionalBoxes[index]
            container.addSubview(box)
            optionalBoxes.append((box, item.id))
        }
        let field = NSTextField(frame: layout.field)
        field.placeholderString = "粘贴页面上的授权码"
        field.alignment = .left
        field.lineBreakMode = .byTruncatingMiddle
        container.addSubview(field)
        let opener = AuthorizePageOpener(url: url, boxes: optionalBoxes, reauthorize: reauthorize)
        let openButton = NSButton(title: "重新打开授权页面", target: opener,
                                  action: #selector(AuthorizePageOpener.openInBrowser))
        openButton.bezelStyle = .rounded
        openButton.frame = layout.openButton
        container.addSubview(openButton)
        alert.accessoryView = container

        let alertWindow = alert.window
        DispatchQueue.main.async { alertWindow.makeFirstResponder(field) }
        NSApp.activate(ignoringOtherApps: true)

        let hiddenBehindAlert = hideWindowsBehindAuthorizationAlert(except: alertWindow)
        defer {
            for window in hiddenBehindAlert.reversed() { window.orderFront(nil) }
            NSApp.activate(ignoringOtherApps: true)
        }

        NSWorkspace.shared.open(url)

        let response = alert.runModal()
        guard response == .alertFirstButtonReturn else { return nil }
        let code = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return code.isEmpty ? nil : code
    }

    private func hideWindowsBehindAuthorizationAlert(except alertWindow: NSWindow) -> [NSWindow] {
        var hidden: [NSWindow] = []
        for window in NSApp.orderedWindows where window !== alertWindow {
            guard window.isVisible,
                  window.level.rawValue <= NSWindow.Level.floating.rawValue else { continue }
            window.orderOut(nil)
            hidden.append(window)
        }
        return hidden
    }

    func disconnectSource(_ id: String) {
        guard nasSources.contains(where: { $0.id == id }) else { return }
        connectIntent.invalidate(id)
        connectTasks[id]?.cancel()
        connectTasks.removeValue(forKey: id)
        setSourceStatus(id) {
            $0.health = .offline
            $0.message = "已断开，配置已保留"
            $0.requiredAction = .retry
            $0.needsOTP = false
            $0.otpRejected = false
        }
        Task { [weak self] in
            await self?.nasConnectionManager.disconnectOne(id)
            guard let self, self.nasSources.contains(where: { $0.id == id }) else { return }
            self.nativeProviders = self.nativeProviders
        }
    }

    func startQuietConnect(config: NASSourceConfig, credential: PendingCredential,
                           interactiveOTP: Bool = false) {
        connectTasks[config.sourceID]?.cancel()
        let task = Task { [weak self] in
            guard let self else { return }
            await self.performConnectQuietly(config: config, credential: credential,
                                             interactiveOTP: interactiveOTP)
        }
        connectTasks[config.sourceID] = task
    }

    func quietConnectStillValid(_ token: SourceConnectIntent.Token) -> Bool {
        guard !Task.isCancelled else { return false }
        guard let current = nasSources.first(where: { $0.id == token.sourceID }) else { return false }
        return connectIntent.isCurrent(token, config: current)
    }
}

final class AuthorizePageOpener: NSObject {
    private var url: URL
    private var requestedOptional: Set<String> = []
    private let boxes: [(button: NSButton, id: String)]
    private let reauthorize: ([String]) async throws -> URL
    private var busy = false

    init(url: URL, boxes: [(button: NSButton, id: String)],
         reauthorize: @escaping ([String]) async throws -> URL) {
        self.url = url
        self.boxes = boxes
        self.reauthorize = reauthorize
    }

    @objc func openInBrowser() {
        guard !busy else { return }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            let selected = boxes.filter { $0.button.state == .on }.map { $0.id }
            if Set(selected) != requestedOptional {
                do {
                    url = try await reauthorize(selected)
                    requestedOptional = Set(selected)
                } catch {
                    let failure = NSAlert()
                    failure.messageText = "权限选择没有生效"
                    failure.informativeText = ConnectionFailureText.describe(error, host: "", port: 0)
                    failure.runModal()
                    return
                }
            }
            NSWorkspace.shared.open(url)
        }
    }
}

extension AppModel {
    var bridgeStateDirectory: URL? { nasConnectionManager.stateDirectory }
    var draftOffersPlainHTTPRetry: Bool { wizard.draftOffersPlainHTTPRetry }
    var draftBusy: Bool { wizard.draftBusy }
    var draftSettling: Bool { wizard.draftSettling }
    var draftAvailableShares: [String] { wizard.draftAvailableShares }
    var draftConnected: Bool { wizard.draftConnected }
    var draftUsesAdminAccount: Bool { wizard.draftUsesAdminAccount }
    var nasTrustCandidate: NASTrustCandidate? { wizard.nasTrustCandidate }
    var adminAccountWarning: String { wizard.adminAccountWarning }
    var draftIdentityChanged: Bool { wizard.draftIdentityChanged }
    var canConnectDraft: Bool { wizard.canConnectDraft }
    var connectDisabledReason: String? { wizard.connectDisabledReason }
    var draftCredentialResetHint: String? { wizard.draftCredentialResetHint }
    var draftAllowsBasePath: Bool { wizard.draftAllowsBasePath }
    var draftUsesPlainHTTP: Bool { wizard.draftUsesPlainHTTP }
    var draftAllowsPlainHTTPChoice: Bool { wizard.draftAllowsPlainHTTPChoice }
    var sharedBridge: (any MyNASBridgeTransport)? { nasConnectionManager.bridge }
    func configureDiagnostics() {
        diagnostics.stateDirectory = { [weak self] in self?.bridgeStateDirectory }
        diagnostics.acceptanceDirectory = {
            guard Bundle.main.object(forInfoDictionaryKey: "FlashFindAcceptanceRecording") as? String == "1" else { return nil }
            return Bundle.main.bundleURL.deletingLastPathComponent()
        }
        CredentialStore.onMutation = { [weak self] mutation in
            let row: [String: Any] = [
                "event": "credentialMutation",
                "at": ISO8601DateFormatter().string(from: Date()),
                "operation": mutation.operation.rawValue,
                "sourceKey": mutation.sourceKey,
                "storedCount": mutation.storedCount,
                "reason": mutation.reason
            ]
            Task { @MainActor in self?.appendDiagnosticRow(row) }
        }
    }
    func recordProviderEvent(_ event:ProviderEvent) {
        diagnostics.recordProviderEvent(event)
    }

    func noteCoreRevisionMismatch(_ m: [String: Any]) {
        guard m["event"] as? String == "coreRevisionMismatch" else { return }
        let expected = m["expected"] as? Int ?? -1
        let actual = m["actual"] as? Int ?? -1
        let text = actual < 0
            ? "搜索核心是旧版本（客户端需要修订号 \(expected)）。客户端源码与打包进去的核心不同步，请重新构建后再试。"
            : "搜索核心与客户端版本不匹配（需要 \(expected)，实际 \(actual)）。请重新构建客户端后再试。"
        nativeNASStatus = text
        draftStatus = text
    }

    func recordSearchFailureTrace(_ m: [String: Any]) {
        guard Bundle.main.object(forInfoDictionaryKey: "FlashFindAcceptanceRecording") as? String == "1" else { return }
        diagnostics.recordSearchFailureTrace(m)
    }

    func recordProtocolEvent(_ m: [String: Any]) {
        diagnostics.recordProtocolEvent(m)
    }

    func ensureProviderCoordinator() {
        guard providerCoordinator == nil || nasConnectionManager.bridge == nil else { return }
        guard let resources = Bundle.main.resourceURL else { nativeNASStatus = "应用缺少搜索资源"; return }
        configureDiagnostics()
        nasConnectionManager.observeProtocol = { [weak self] message in
            self?.noteCoreRevisionMismatch(message)
            self?.recordSearchFailureTrace(message)
            self?.recordProtocolEvent(message)
        }
        nasConnectionManager.onDiagnostic = { [weak self] row in self?.diagnostics.append(row) }
        nasConnectionManager.onProvidersChanged = { [weak self] providers in
            guard let self else { return }
            self.nativeProviders = providers
            let orderedIDs = SearchProviderList.orderedSourceIDs(
                localSourceID: self.localProvider.source.id,
                appSourceID: self.appProvider.source.id,
                nasSourceIDs: providers.values.map(\.source.id))
            var bySourceID: [String: any SearchProvider] = [:]
            var allProviders: [any SearchProvider] = [self.localProvider, self.appProvider]
            allProviders.append(contentsOf: providers.values.map { $0 as any SearchProvider })
            for provider in allProviders { bySourceID[provider.source.id] = provider }
            self.providerCoordinator = SearchCoordinator(providers: orderedIDs.compactMap { bySourceID[$0] })
        }
        guard nasConnectionManager.ensureBridge(resourceDirectory: resources) else {
            nativeNASStatus = "应用缺少搜索资源"
            return
        }
        rebuildNativeProviders()
    }

    func appendDiagnosticRow(_ row: [String: Any]) {
        diagnostics.append(row)
    }

    func attachAutoReconnect(_ provider: NASSearchProvider) {
        nasConnectionManager.attachAutoReconnect(provider)
    }

    func rebuildNativeProviders() {
        nasConnectionManager.rebuild(configs: nasSources,
                               queryBudgetMs: max(1, min(120, nativeSearchTimeoutSeconds)) * 1000,
                               mountService: mountService)
    }

    var nasSources: [NASSourceConfig] {
        get { wizard.nasSources }
        set { wizard.nasSources = newValue }
    }
    var nasSourceStatus: [String: NASSourceStatus] {
        get { wizard.nasSourceStatus }
        set { wizard.nasSourceStatus = newValue }
    }
    var nativeProviders: [String: NASSearchProvider] {
        get { wizard.nativeProviders }
        set { wizard.nativeProviders = newValue }
    }
    var selectedSourceID: String? {
        get { wizard.selectedSourceID }
        set { wizard.selectedSourceID = newValue }
    }
    var nativeNASPassword: String {
        get { wizard.nativeNASPassword }
        set { wizard.nativeNASPassword = newValue }
    }
    var nativeNASOTP: String {
        get { wizard.nativeNASOTP }
        set { wizard.nativeNASOTP = newValue }
    }
    var draftAuthorizeCode: String {
        get { wizard.draftAuthorizeCode }
        set { wizard.draftAuthorizeCode = newValue }
    }
    var draftAwaitingAuthorizeCode: Bool { wizard.draftAwaitingAuthorizeCode }
    var draftSource: NASSourceConfig {
        get { wizard.draftSource }
        set { wizard.draftSource = newValue }
    }
    var draftStatus: String {
        get { wizard.draftStatus }
        set { wizard.draftStatus = newValue }
    }
    typealias NASTrustCandidate = NASSourceWizardController.NASTrustCandidate

    func loadNativeSources() {
        guard !AppEnvironment.isPreview else { return }
        guard let data = preferences.data(forKey: NASSourceWizardController.sourcesStorageKey) else { return }
        do {
            var decoded = try JSONDecoder().decode([NASSourceConfig].self, from: data)
            guard Set(decoded.map(\.id)).count == decoded.count else {
                nativeNASStatus = "已保存的 NAS 来源配置有重复项，未加载；请到设置里重新添加"
                return
            }
            for index in decoded.indices { decoded[index].normalizeHost() }
            let needsPort = decoded.filter { !$0.hasEffectivePort }
            nasSources = decoded
            selectedSourceID = decoded.first?.id
            for source in decoded {
                setSourceStatus(source.id) {
                    if !source.hasEffectivePort {
                        $0.health = .needsAttention
                        $0.message = "请补填端口后再连接"
                        $0.requiredAction = .continueSetup
                    } else if source.isSearchConfigured {
                        $0.health = .offline
                        $0.message = "已保存，尚未连接"
                        $0.requiredAction = .retry
                    } else {
                        $0.health = .unconfigured
                        $0.message = "请完成账号与搜索位置配置"
                        $0.requiredAction = .continueSetup
                    }
                    $0.selectedScope = source.scopes.joined(separator: "、")
                }
            }
            if !needsPort.isEmpty {
                nativeNASStatus = "有 \(needsPort.count) 台 NAS 需要补填端口（之前是自动探测的）"
            }
            rebuildNativeProviders()
        } catch {
            nativeNASStatus = "无法读取 NAS 来源配置：\(error.localizedDescription)。原配置已保留。"
        }
    }
}

extension AppModel {

    func unlockCredentialsAndReplay() {
        guard !AppEnvironment.isPreview, credentialAccessAllowed else { return }
        let candidates = nasSources.filter {
            $0.enabled && $0.isConnectConfigured && $0.rememberPassword
        }
        guard !candidates.isEmpty else { return }
        if CredentialStore.vaultNeedsUnlock {
            unlockVaultWithFocusGuard()
        }
        lastRecoveryReplayAt = Date()
        replayPendingSources(reason: "startupUnlock")
    }

    private func unlockVaultWithFocusGuard() {
        let before = searchPanelVisibilityBeforeSystemPrompt?() ?? .unknown
        NSApp.activate(ignoringOtherApps: true)
        _ = SystemPromptGuard.shared.around {
            CredentialStore.unlockVaultForStartup()
        }
        onSystemPromptFinished?(before)
    }

    func replayAfterInteractiveRead() {
        guard !AppEnvironment.isPreview else { return }
        if let last = lastRecoveryReplayAt,
           Date().timeIntervalSince(last) < NetworkRecoveryPolicy.replayDebounce { return }
        lastRecoveryReplayAt = Date()
        replayPendingSources(reason: "interactiveUnlock")
    }

    func replayPendingSources(reason: String) {
        guard !AppEnvironment.isPreview else { return }
        var replayed = 0
        for source in nasSources {
            let status = sourceStatus(source.id)
            let action = status.requiredAction
            let needsLogin = action == .login || action == .retry
                || status.health == .needsAttention || status.health == .offline
            let ready = nativeProviders[source.id]?.ready ?? false
            let running = connectTasks[source.id] != nil
            guard NetworkRecoveryPolicy.shouldReplaySource(
                isEnabled: source.enabled,
                isConnectConfigured: source.isConnectConfigured,
                rememberPassword: source.rememberPassword,
                providerReady: ready,
                connectTaskRunning: running,
                needsLogin: needsLogin) else { continue }
            guard let secret = SecureStorage.read(account: source.credentialAccount,
                                                  identity: source.credentialIdentity),
                  !secret.isEmpty else { continue }
            replayed += 1
            setSourceStatus(source.id) {
                $0.health = .connecting
                $0.message = "正在自动连接…"
                $0.requiredAction = nil
            }
            startQuietConnect(config: source,
                              credential: PendingCredential(password: secret, otp: nil))
        }
        var row: [String: Any] = ["at": ISO8601DateFormatter().string(from: Date()),
                                  "event": "replayPendingSources", "detail": reason,
                                  "vaultPrimed": !CredentialStore.vaultNeedsUnlock,
                                  "replayed": replayed]
        if let problem = CredentialStore.currentProblem {
            row["problem"] = problem.summary
        }
        diagnostics.append(row)
    }

    func startNetworkRecoveryMonitor() {
        guard networkPathMonitor == nil else { return }
        let monitor = NWPathMonitor()
        let queue = DispatchQueue(label: "com.flashfind.v2.network-recovery")
        monitor.pathUpdateHandler = { [weak self] path in
            let satisfied = path.status == .satisfied
            Task { @MainActor in self?.handleNetworkPath(satisfied: satisfied) }
        }
        monitor.start(queue: queue)
        networkPathMonitor = monitor
        networkRecoveryQueue = queue
    }

    func stopNetworkRecoveryMonitor() {
        (networkPathMonitor as? NWPathMonitor)?.cancel()
        networkPathMonitor = nil
        networkRecoveryQueue = nil
    }

    func handleNetworkPath(satisfied: Bool) {
        guard let previous = networkWasSatisfied else {
            networkWasSatisfied = satisfied
            return
        }
        networkWasSatisfied = satisfied
        let gap = lastRecoveryReplayAt.map { Date().timeIntervalSince($0) }
        guard NetworkRecoveryPolicy.shouldReplay(wasSatisfied: previous,
                                                  isSatisfied: satisfied,
                                                  secondsSinceLastReplay: gap) else { return }
        lastRecoveryReplayAt = Date()
        if CredentialStore.vaultNeedsUnlock { unlockVaultWithFocusGuard() }
        replayPendingSources(reason: "networkRestored")
    }
}

extension AppModel {
    func autoConnectSavedSources() {
        guard !AppEnvironment.isPreview else { return }
        let candidates = nasSources.filter {
            $0.enabled && $0.isConnectConfigured && $0.rememberPassword
        }
        guard !candidates.isEmpty else {
            for source in nasSources where source.enabled && source.isConnectConfigured && !source.rememberPassword {
                setSourceStatus(source.id) {
                    $0.health = .offline
                    $0.message = "未保存密码，需要时手动连接一次"
                    $0.requiredAction = .login
                }
            }
            return
        }
        for source in candidates {
            guard let secret = SecureStorage.read(account: source.credentialAccount,
                                                   identity: source.credentialIdentity),
                  !secret.isEmpty else {
                let problem = CredentialStore.currentProblem
                setSourceStatus(source.id) {
                    $0.health = .needsAttention
                    $0.message = problem == .notAuthorized
                        ? "点击「登录」以使用已保存的密码，需要时系统会请求钥匙串授权"
                        : "本机没有保存密码，请连接一次"
                    $0.requiredAction = .login
                }
                continue
            }
            setSourceStatus(source.id) {
                $0.health = .connecting
                $0.message = "正在自动连接…"
                $0.requiredAction = nil
            }
            let credential = PendingCredential(password: secret, otp: nil)
            startQuietConnect(config: source, credential: credential)
        }
    }

    func performConnectQuietly(config: NASSourceConfig, credential: PendingCredential,
                               interactiveOTP: Bool = false) async {
        guard sharedBridge != nil else { return }
        let token = connectIntent.begin(config)
        let runner = NASAutoConnectRunner()
        runner.stillValid = { [weak self] in self?.quietConnectStillValid(token) ?? false }
        runner.attempt = { [weak self] in
            guard let self else { return false }
            return try await self.quietConnectSteps(config: config, credential: credential, token: token)
        }
        runner.log = { [weak self] detail in
            self?.diagnostics.append(["at": ISO8601DateFormatter().string(from: Date()),
                                      "event": "autoConnect",
                                      "sourceID": config.sourceID,
                                      "detail": detail])
        }
        switch await runner.run() {
        case .connected, .settled: return
        case let .failed(_, error):
            let otp = ConnectionFailureText.otpFailure(error)
            if interactiveOTP, let otp {
                await retryWithOTPUntilAnswered(config: config, password: credential.password,
                                                token: token, failure: otp)
                return
            }
            if case let .authorizationRequired(url, validFor, rejected, scopes) = error as? FlashFindError {
                if interactiveOTP {
                    await retryWithAuthorizeCodeUntilAnswered(
                        config: config, password: credential.password, token: token,
                        url: url, validFor: validFor, rejected: rejected, scopes: scopes)
                } else {
                    setSourceStatus(config.id) {
                        $0.health = .needsAttention
                        $0.message = ConnectionFailureText.authorizationNeededHint
                        $0.requiredAction = .login
                    }
                }
                return
            }
            let flags = ConnectionOTPFlags.failed(otpFailure: otp)
            setSourceStatus(config.id) {
                $0.health = .needsAttention
                $0.message = "自动连接失败："
                    + ConnectionFailureText.describe(error, host: config.hostName, port: config.effectivePort)
                $0.requiredAction = otp == nil ? .retry : .login
                $0.needsOTP = flags.needsOTP
                $0.otpRejected = flags.otpRejected
            }
        }
    }

    private func retryWithOTPUntilAnswered(config: NASSourceConfig, password: String,
                                           token: SourceConnectIntent.Token,
                                           failure: OTPFailure) async {
        let outcome = await OTPSession().run(
            initial: failure,
            isValid: { self.quietConnectStillValid(token) },
            willAsk: { failure in
                let rejected = failure == .rejected
                self.setSourceStatus(config.id) {
                    $0.health = .needsAttention
                    $0.message = rejected
                        ? "动态码输入错误，请重新输入"
                        : "这台设备需要两步验证码，正在等待你输入"
                    $0.requiredAction = .login
                    $0.needsOTP = true
                    $0.otpRejected = rejected
                }
            },
            ask: { failure in
                await self.askForOTP(sourceName: config.displayName, failure: failure)
            },
            attempt: { code in
                self.setSourceStatus(config.id) {
                    $0.health = .connecting
                    $0.message = "正在用已保存的密码和动态码连接…"
                    $0.requiredAction = nil
                }
                _ = try await self.quietConnectSteps(
                    config: config,
                    credential: PendingCredential(password: password, otp: code),
                    token: token)
            },
            describeFailure: { error in
                ConnectionFailureText.describe(error, host: config.hostName,
                                               port: config.effectivePort)
            })

        switch outcome {
        case .connected, .invalidated:
            return
        case .cancelled:
            let rejected = sourceStatus(config.id).otpRejected
            setSourceStatus(config.id) {
                $0.health = .needsAttention
                $0.message = ConnectionFailureText.otpRetryHint(buttonTitle: "登录")
                $0.requiredAction = .login
                $0.needsOTP = true
                $0.otpRejected = rejected
            }
        case .failed(let message):
            setSourceStatus(config.id) {
                $0.health = .needsAttention
                $0.message = "连接失败：" + message
                $0.requiredAction = .login
                $0.needsOTP = false
                $0.otpRejected = false
            }
        }
    }

    private func retryWithAuthorizeCodeUntilAnswered(config: NASSourceConfig, password: String,
                                                     token: SourceConnectIntent.Token,
                                                     url: URL, validFor: TimeInterval,
                                                     rejected: Bool,
                                                     scopes: [NASAuthorizationScope]) async {
        var url = url
        var validFor = validFor
        var rejected = rejected
        var scopes = scopes
        while true {
            guard quietConnectStillValid(token) else { return }
            setSourceStatus(config.id) {
                $0.health = .needsAttention
                $0.message = rejected
                    ? "上一次的授权码没有被接受，请重新授权"
                    : "这台设备要在浏览器里完成授权，正在等待你操作"
                $0.requiredAction = .login
            }
            guard let code = await askForAuthorizeCode(config: config, password: password,
                                                       url: url, validFor: validFor,
                                                       rejected: rejected, scopes: scopes) else {
                setSourceStatus(config.id) {
                    $0.health = .needsAttention
                    $0.message = ConnectionFailureText.authorizationCancelled
                    $0.requiredAction = .login
                }
                return
            }
            guard quietConnectStillValid(token) else { return }
            setSourceStatus(config.id) {
                $0.health = .connecting
                $0.message = "正在用授权码连接…"
                $0.requiredAction = nil
            }
            do {
                _ = try await quietConnectSteps(
                    config: config,
                    credential: PendingCredential(password: password, otp: nil, authorizeCode: code),
                    token: token)
                return
            } catch {
                guard quietConnectStillValid(token) else { return }
                if case let .authorizationRequired(newURL, newValidFor, newRejected, newScopes) =
                    error as? FlashFindError {
                    url = newURL; validFor = newValidFor; rejected = newRejected; scopes = newScopes
                    continue
                }
                setSourceStatus(config.id) {
                    $0.health = .needsAttention
                    $0.message = "连接失败："
                        + ConnectionFailureText.describe(error, host: config.hostName,
                                                         port: config.effectivePort)
                    $0.requiredAction = .login
                }
                return
            }
        }
    }

    private func askForAuthorizeCode(config: NASSourceConfig, password: String,
                                     url: URL, validFor: TimeInterval, rejected: Bool,
                                     scopes: [NASAuthorizationScope]) async -> String? {
        let bridge = sharedBridge
        return await withCheckedContinuation { continuation in
            Task { @MainActor in
                let code = await promptForAuthorizeCode(sourceName: config.displayName, url: url,
                                                  validFor: validFor, rejected: rejected,
                                                  scopes: scopes) { selected in
                    guard let bridge else {
                        throw FlashFindError.message("连接已中断，请重新点「登录」")
                    }
                    let probe = NASSearchProvider(bridge: bridge, config: config, port: config.port)
                    do {
                        try await probe.login(account: config.username, password: password,
                                              otp: nil, authorizeCode: nil,
                                              optionalScopes: selected)
                        throw FlashFindError.message("这台设备已经可以直接连接，无需再授权")
                    } catch let error as FlashFindError {
                        if case let .authorizationRequired(newURL, _, _, _) = error { return newURL }
                        throw error
                    }
                }
                continuation.resume(returning: code)
            }
        }
    }

    private func askForOTP(sourceName: String, failure: OTPFailure?) async -> String? {
        await withCheckedContinuation { continuation in
            Task { @MainActor in
                continuation.resume(returning: promptForOTP(sourceName: sourceName, failure: failure))
            }
        }
    }

    func quietConnectSteps(config: NASSourceConfig, credential: PendingCredential,
                                   token: SourceConnectIntent.Token) async throws -> Bool {
        guard let sharedBridge else { return false }
        let provider = NASSearchProvider(bridge: sharedBridge, config: config, port: config.port)
        provider.queryBudgetMs = max(1, min(120, nativeSearchTimeoutSeconds)) * 1000
        provider.mountService = mountService
        attachAutoReconnect(provider)
        do {
            if credential.authorizeCode == nil {
                await resetCoreSource(config.sourceID)
                guard quietConnectStillValid(token) else { return false }
                let discovered = try await provider.discover()
                guard quietConnectStillValid(token) else { return false }
                if discovered["candidate"] != nil {
                    setSourceStatus(config.id) {
                        $0.health = .needsAttention
                        $0.message = "证书需要重新确认，请在来源详情里点「继续设置」"
                        $0.requiredAction = .continueSetup
                    }
                    return false
                }
            }
            try await provider.login(account: config.username, password: credential.password,
                                     otp: credential.otp, authorizeCode: credential.authorizeCode)
            guard quietConnectStillValid(token) else { return false }
            let shares: [String]
            do {
                shares = try await provider.loadShares()
            } catch {
                guard quietConnectStillValid(token) else { return false }
                setSourceStatus(config.id) {
                    $0.health = .needsAttention
                    $0.message = "读取共享目录失败："
                        + ConnectionFailureText.describe(error, host: config.hostName, port: config.effectivePort)
                    $0.requiredAction = .continueSetup
                }
                return false
            }
            guard quietConnectStillValid(token) else { return false }
            var scopes = config.scopes.filter { shares.contains($0) }
            if scopes.isEmpty, shares.count == 1 { scopes = [shares[0]] }
            if !scopes.isEmpty { _ = try await provider.selectScopes(scopes) }
            guard quietConnectStillValid(token) else { return false }
            guard provider.ready else {
                setSourceStatus(config.id) {
                    $0.health = .needsAttention
                    $0.message = shares.isEmpty ? "该账号确实没有任何共享目录" : "请选择搜索位置"
                    $0.availableShares = shares
                    $0.requiredAction = .continueSetup
                }
                return false
            }
            var effective = config
            effective.scopes = scopes
            if let index = nasSources.firstIndex(where: { $0.id == effective.id }) {
                nasSources[index] = effective; persistSources()
            }
            guard quietConnectStillValid(token) else { return false }
            nasConnectionManager.install(provider)
            let flags = ConnectionOTPFlags.connected()
            setSourceStatus(effective.id) {
                $0.health = .ready
                $0.message = scopes.count == 1
                    ? "搜索位置：\(scopes[0])"
                    : "已选择 \(scopes.count) 个搜索位置"
                $0.requiredAction = nil
                $0.needsOTP = flags.needsOTP
                $0.otpRejected = flags.otpRejected
                $0.selectedScope = scopes.joined(separator: "、")
                $0.availableShares = shares
                $0.discoveredPort = effective.port
            }
            invalidate()
            changedQuery(remote: true)
            return true
        } catch {
            guard quietConnectStillValid(token) else { return false }
            throw error
        }
    }
}
