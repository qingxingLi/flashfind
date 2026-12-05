import AppKit
import FlashFindCore

@MainActor
final class NASSourceWizardController: ObservableObject {

    private let preferences: any ClientPreferences

    init(preferences: any ClientPreferences) {
        self.preferences = preferences
    }

    @Published var nasSources: [NASSourceConfig] = []
    @Published var nasSourceStatus: [String: NASSourceStatus] = [:]
    @Published var nativeProviders: [String: NASSearchProvider] = [:]
    @Published var selectedSourceID: String?

    @Published var deviceEvidence: [String: DeviceReachability.Evidence] = [:]

    @Published var nativeNASPassword = ""
    @Published var nativeNASOTP = ""
    var otpPrompter: ((String, OTPFailure?) -> String?)?
    private var otpFailureStatus = ""

    @Published var draftAuthorizeCode = ""
    @Published var draftAwaitingAuthorizeCode = false
    @Published var draftSource = NASSourceConfig()
    @Published var draftStatus = ""
    @Published var draftOffersPlainHTTPRetry = false
    @Published var draftBusy = false
    @Published private(set) var draftSettling = false
    @Published var draftAvailableShares: [String] = []
    @Published var draftConnected = false
    func setDraftStatus(_ message: String) { draftStatus = message }
    @Published var nasTrustCandidate: NASTrustCandidate?

    private var pendingCredential: PendingCredential?
    private var draftTeardownTask: Task<Void, Never>?
    private var draftSession: DraftSession = .none

    private var draftGeneration = 0

    private var draftOriginalEndpoint: (host: String, username: String)?

    private let attemptGate = ConnectionAttemptGate()
    static let sourcesStorageKey = NASSourcePersistence.storageKey

    struct PendingCredential {
        let password: String
        let otp: String?
        var authorizeCode: String? = nil
    }

    var makeBridge: () -> (any MyNASBridgeTransport)? = { nil }
    var resolveMountService: () -> SMBMountService = { SMBMountService() }
    var queryBudgetSeconds: () -> Int = { 60 }
    var ensureCoordinator: () -> Void = {}
    var rebuildProviders: () -> Void = {}
    var onInvalidate: () -> Void = {}
    var onSearch: () -> Void = {}
    var attachAutoReconnect: (NASSearchProvider) -> Void = { _ in }
    var resetCore: (String) async -> Void = { _ in }
    var ensureNASSearchEnabled: () -> Void = {}
    var connectIntent = SourceConnectIntent()
    var installProvider: (NASSearchProvider) -> Void = { _ in }

    private var sharedBridge: (any MyNASBridgeTransport)? { makeBridge() }
    private var mountService: SMBMountService { resolveMountService() }
    private var nativeSearchTimeoutSeconds: Int { queryBudgetSeconds() }
    private func ensureProviderCoordinator() { ensureCoordinator() }
    private func rebuildNativeProviders() { rebuildProviders() }
    private func invalidate() { onInvalidate() }
    private func changedQuery() { onSearch() }

    func addSource() {
        endDraftInput()
        var draft = NASSourceConfig()
        draft.name = ""
        draftSource = draft; selectedSourceID = nil
        nasTrustCandidate = nil; draftAvailableShares = []; draftStatus = ""; draftConnected = false
        draftOriginalEndpoint = nil
        otpFailureStatus = ""
    }

    func editSource(_ id: String) {
        guard let source = nasSources.first(where: { $0.id == id }) else { return }
        endDraftInput()
        draftSource = source; selectedSourceID = id
        draftOriginalEndpoint = (source.hostName, source.username)
        nasTrustCandidate = nil
        draftAvailableShares = nativeProviders[id]?.availableShares ?? []
        draftStatus = ""; draftConnected = nativeProviders[id]?.ready ?? false
        draftUsesAdminAccount = nativeProviders[id]?.isManagerAccount ?? false
        otpFailureStatus = ""
        if let live = nativeProviders[id], live.ready {
            if live.hasPendingTeardown {
                let generation = draftGeneration
                draftSettling = true
                draftStatus = "正在读取这台 NAS 的当前搜索位置…"
                Task { [weak self] in
                    await live.drainTeardown()
                    self?.adoptLiveSession(live, sourceID: id, generation: generation)
                }
            } else {
                adoptLiveSession(live, sourceID: id, generation: draftGeneration)
            }
        }
        if !draftConnected, source.rememberPassword {
            draftStatus = "点「连接」后使用已保存的密码，需要时系统会请求钥匙串授权"
        }
    }

    private func adoptLiveSession(_ live: NASSearchProvider, sourceID: String, generation: Int) {
        defer {
            if WizardDraftDecision.shouldReleaseSettling(generation: generation,
                                                         currentGeneration: draftGeneration) {
                draftSettling = false
            }
        }
        guard WizardDraftDecision.mayAdoptLiveSession(
                  generation: generation,
                  currentGeneration: draftGeneration,
                  selectedSourceID: selectedSourceID,
                  sourceID: sourceID,
                  liveStillRegistered: nativeProviders[sourceID] === live,
                  liveReady: live.ready) else { return }
        draftSession = .borrowed(live)
        if !live.availableShares.isEmpty { draftAvailableShares = live.availableShares }
        draftSource.scopes = live.config.scopes
        draftConnected = true
    }

    @discardableResult
    func saveDraft(rebuildProviders: Bool = true) -> Bool {
        if let message = draftValidationMessage() { draftStatus = message; return false }
        var draft = draftSource
        draft.normalizeHost()
        if let index = nasSources.firstIndex(where: { $0.id == draft.id }) {
            let previous = nasSources[index]
            if previous.hostName != draft.hostName || previous.username != draft.username {
                draft.certificateSHA256 = ""; draft.allowExpiredCertificate = false; draft.scopes = []
                if !AppEnvironment.isPreview {
                    SecureStorage.delete(account: previous.credentialAccount, reason: "地址或账号已改动，旧密码不再适用")
                }
                identityChangedForCredentialReset = true
            }
            nasSources[index] = draft
        } else {
            nasSources.append(draft)
        }
        selectedSourceID = draft.id
        draftSource = draft
        persistSources()
        ensureProviderCoordinator()
        if rebuildProviders { rebuildNativeProviders() }
        draftStatus = identityChangedForCredentialReset
            ? "已保存 \(draft.displayName)。服务器或账号变了，请重新输入密码连接。"
            : "已保存 \(draft.displayName)"
        identityChangedForCredentialReset = false
        return true
    }
    private func draftValidationMessage() -> String? {
        draftSource.saveBlockingReason
    }

    private var identityChangedForCredentialReset = false

    @Published private(set) var draftUsesAdminAccount = false

    var adminAccountWarning: String {
        "你正在用管理员账号搜索。管理员能看到这台 NAS 上的全部共享，因此闪寻能搜到的范围不受「你被授予了哪些目录」限制。如果这台机器上有你不希望被搜到的内容，请改用一个只授权了目标目录的普通账号。"
    }

    var draftIdentityChanged: Bool {
        guard let original = draftOriginalEndpoint else { return false }
        return original.host != draftSource.hostName || original.username != draftSource.username
    }

    private var canRequestStoredPasswordForDraft: Bool {
        StoredPasswordAccess.canRequestStoredPassword(
            rememberPassword: draftSource.rememberPassword,
            identityChanged: draftIdentityChanged)
    }

    var canConnectDraft: Bool {
        ConnectButtonState.canConnect(busy: draftBusy,
                                      host: draftSource.hostName,
                                      hasPort: draftSource.hasEffectivePort,
                                      username: draftSource.username,
                                      hasTypedPassword: !nativeNASPassword.isEmpty,
                                      hasStoredPassword: canRequestStoredPasswordForDraft,
                                      requiresCredential: draftSource.vendor.requiresAccountPassword)
    }

    var connectDisabledReason: String? {
        ConnectButtonState.disabledReason(busy: draftBusy,
                                          host: draftSource.hostName,
                                          hasPort: draftSource.hasEffectivePort,
                                          username: draftSource.username,
                                          hasTypedPassword: !nativeNASPassword.isEmpty,
                                          hasStoredPassword: canRequestStoredPasswordForDraft,
                                          requiresCredential: draftSource.vendor.requiresAccountPassword)
    }

    var draftCredentialResetHint: String? {
        draftIdentityChanged ? "地址或账号已改动，需要重新输入密码（旧密码属于原来的地址，不能拿过来用）。" : nil
    }

    func removeSource(_ id: String) {
        guard let index = nasSources.firstIndex(where: { $0.id == id }) else { return }
        let removed = nasSources.remove(at: index)
        nasSourceStatus.removeValue(forKey: id)
        if let provider = nativeProviders[id] { Task { await provider.disconnect() } }
        nativeProviders.removeValue(forKey: id)
        if selectedSourceID == id { selectedSourceID = nasSources.first?.id }
        if !AppEnvironment.isPreview {
            CredentialStore.removeSource(removed)
        }
        persistSources(); rebuildNativeProviders(); invalidate(); changedQuery()
    }

    func setDraftRememberPassword(_ value: Bool) {
        draftSource.rememberPassword = value
        guard !AppEnvironment.isPreview else { return }
        CredentialStore.applyRememberPassword(value, config: draftSource)
    }

    func setDraftPort(_ text: String) {
        let value = PortField.parse(text) ?? 0
        if draftSource.port != value { draftSource.port = value }
    }

    var draftAllowsBasePath: Bool { draftSource.vendor.allowsBasePath }

    func setDraftBasePath(_ text: String) {
        guard draftSource.vendor.allowsBasePath else { return }
        let parsed = BasePathField.parse(text)
        if draftSource.basePath != parsed { draftSource.basePath = parsed }
    }

    func setDraftVendor(_ vendor: NASSourceConfig.Vendor) {
        guard draftSource.vendor != vendor else { return }
        cancelDraft()
        draftSource.adoptVendor(vendor)
    }

    func applyDiscoveredDevice(_ device: DiscoveredDevice) {
        cancelDraft()
        draftSource = DiscoveredDeviceDraft.apply(device, to: draftSource)
        draftStatus = ""
    }

    var draftUsesPlainHTTP: Bool { draftSource.usesPlainHTTP }
    var draftAllowsPlainHTTPChoice: Bool { draftSource.vendor.allowsPlainHTTPChoice }

    func setDraftPlainHTTP(_ value: Bool) {
        guard draftSource.vendor.allowsPlainHTTPChoice else { return }
        draftSource.usePlainHTTP = value
    }

    func setSourceEnabled(_ id: String, _ value: Bool) {
        guard let index = nasSources.firstIndex(where: { $0.id == id }) else { return }
        nasSources[index].enabled = value
        if value { ensureNASSearchEnabled() }
        persistSources(); rebuildNativeProviders(); invalidate(); changedQuery()
    }

    func persistSources() {
        guard !AppEnvironment.isPreview, let data = try? JSONEncoder().encode(nasSources) else { return }
        preferences.set(data, forKey: Self.sourcesStorageKey)
    }

    func renameSource(_ id: String, to rawName: String) {
        guard let index = nasSources.firstIndex(where: { $0.id == id }) else { return }
        guard NASSourceRename.isRename(stored: nasSources[index].name, to: rawName) else { return }
        let name = NASSourceRename.normalized(rawName)
        nasSources[index].name = name
        persistSources()
        nativeProviders[id]?.updateDisplayName(name)
    }

    func setSourceStatus(_ id: String, _ mutate: (inout NASSourceStatus) -> Void) {
        var status = nasSourceStatus[id] ?? NASSourceStatus()
        mutate(&status)
        nasSourceStatus[id] = status
    }

    struct NASTrustCandidate: Identifiable {
        let candidateID: String
        let sha256: String
        let host: String
        let port: Int
        let expired: Bool
        var id: String { candidateID }
        var displayFingerprint: String {
            stride(from: 0, to: sha256.count, by: 2).map { index -> String in
                let start = sha256.index(sha256.startIndex, offsetBy: index)
                let end = sha256.index(start, offsetBy: min(2, sha256.distance(from: start, to: sha256.endIndex)))
                return String(sha256[start..<end]).uppercased()
            }.joined(separator: ":")
        }
    }

    func discardPendingProvider() { draftSession = .none }

    func connectDraft() {
        ensureProviderCoordinator()
        guard !draftBusy else {
            draftStatus = "上一次连接还在进行中，请稍候……"
            return
        }
        guard !draftSettling else {
            draftStatus = "正在读取这台 NAS 的当前搜索位置，请稍候……"
            return
        }
        var config = draftSource
        config.normalizeHost()
        draftAwaitingAuthorizeCode = false
        guard !config.hostName.isEmpty else { draftStatus = "请填写 NAS 地址"; return }
        guard config.hasEffectivePort else {
            draftStatus = "请填写端口，或把端口直接写在地址里（如 192.0.2.96:5001）"
            return
        }
        if config.vendor.requiresAccountPassword,
           config.username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            draftStatus = "请填写 NAS 账号"
            return
        }
        draftSource = config
        guard config.vendor.hasAdapter else {
            draftStatus = config.vendor.supportMessage
            return
        }
        let storedPassword: String? = StoredPasswordAccess.shouldReadStoredPassword(
            typedPasswordIsEmpty: nativeNASPassword.isEmpty,
            rememberPassword: config.rememberPassword,
            identityChanged: draftIdentityChanged)
            ? SystemPromptGuard.shared.around {
                SecureStorage.read(account: config.credentialAccount,
                                   identity: config.credentialIdentity, allowInteraction: true)
            }
            : nil
        let credential: PendingCredential
        if config.vendor.requiresAccountPassword {
            guard let picked = NASCredentialPick.pick(typedPassword: nativeNASPassword,
                                                      storedPassword: storedPassword,
                                                      otp: nativeNASOTP) else {
                draftStatus = draftIdentityChanged ? "地址或账号已改动，请重新输入密码"
                    : (CredentialStore.currentProblem?.summary ?? "请输入密码")
                return
            }
            credential = PendingCredential(password: picked.password, otp: picked.otp)
        } else {
            credential = PendingCredential(password: storedPassword ?? "", otp: nil,
                                           authorizeCode: AuthorizeCodeField.optional(draftAuthorizeCode))
        }
        pendingCredential = credential
        let attempt = beginAttempt()
        Task { await performConnect(config: config, credential: credential, attempt: attempt) }
    }

    @discardableResult
    private func beginAttempt() -> Int {
        let attempt = attemptGate.next()
        draftBusy = true
        draftOffersPlainHTTPRetry = false
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 90_000_000_000)
            guard let self, self.isCurrentAttempt(attempt), self.draftBusy else { return }
            self.draftBusy = false
            self.clearPendingCredential()
            self.draftStatus = "连接超时。请检查地址、端口与网络，然后重试。"
        }
        return attempt
    }

    private func isCurrentAttempt(_ attempt: Int) -> Bool { attemptGate.isCurrent(attempt) }

    private var connectToken: SourceConnectIntent.Token?

    private func attemptStillValid(_ attempt: Int) -> Bool {
        guard isCurrentAttempt(attempt) else { return false }
        guard let token = connectToken else { return true }
        return connectIntent.isCurrent(token)
    }

    @discardableResult
    private func beginConnectIntent(_ config: NASSourceConfig) -> SourceConnectIntent.Token {
        let token = connectIntent.begin(config)
        connectToken = token
        return token
    }

    private func makeProvider(_ bridge: any MyNASBridgeTransport,
                              config: NASSourceConfig, port: Int) -> NASSearchProvider {
        let provider = NASSearchProvider(bridge: bridge, config: config, port: port)
        provider.queryBudgetMs = SearchTimeoutBudget.queryBudgetMs(seconds: nativeSearchTimeoutSeconds)
        provider.mountService = mountService
        attachAutoReconnect(provider)
        return provider
    }

    private func performConnect(config: NASSourceConfig, credential: PendingCredential, attempt: Int) async {
        guard let sharedBridge else {
            if isCurrentAttempt(attempt) {
                draftBusy = false
                draftStatus = "应用缺少搜索资源"
            }
            clearPendingCredential()
            return
        }
        guard isCurrentAttempt(attempt) else { clearPendingCredential(); return }
        beginConnectIntent(config)
        draftBusy = true
        defer { if isCurrentAttempt(attempt) { draftBusy = false } }
        draftStatus = "正在连接…"
        var effective = config
        effective.port = effective.effectivePort
        draftSource = effective
        do {
            let resumingAuthorization = AuthorizationSessionResume.shouldResume(
                hasAuthorizeCode: credential.authorizeCode != nil,
                pendingEndpoint: pendingAuthorizationEndpoint,
                host: effective.hostName,
                port: effective.port)
            if !resumingAuthorization {
                await resetCoreSource(effective.sourceID)
                pendingAuthorizationEndpoint = nil
                guard attemptStillValid(attempt) else { clearPendingCredential(); return }
            }
            let provider = makeProvider(sharedBridge, config: effective, port: effective.port)

            if !resumingAuthorization {
                let discovered = try await provider.discover()
                guard attemptStillValid(attempt) else { clearPendingCredential(); return }
                if let candidate = discovered["candidate"] as? [String: Any],
                   let candidateID = candidate["candidateID"] as? String, let digest = candidate["sha256"] as? String {
                    nasTrustCandidate = NASTrustCandidate(candidateID: candidateID, sha256: digest,
                                                          host: effective.hostName, port: effective.port,
                                                          expired: candidate["expired"] as? Bool ?? false)
                    draftStatus = "请核对证书指纹，确认后再登录"
                    return
                }
            }
            await finishLogin(config: effective, provider: provider, credential: credential, attempt: attempt)
        } catch {
            guard attemptStillValid(attempt) else { clearPendingCredential(); return }
            draftSession = .none
            draftConnected = false
            let reason = ConnectionFailureText.describe(error, host: effective.hostName, port: effective.port)
            finishFailedAttempt(error: error, config: effective, prefix: "连接失败：", reason: reason)
        }
    }

    private func finishFailedAttempt(error: Error, config: NASSourceConfig,
                                     prefix: String, reason: String) {
        pendingAuthorizationEndpoint = nil
        let flash = error as? FlashFindError
        var apiCode: Int?
        var isCoreFailure = false
        if case let .coreFailure(_, _, code)? = flash { isCoreFailure = true; apiCode = code }
        let otp = ConnectionFailureText.otpFailure(error)
        let offer = PlainHTTPRetryOffer.shouldOffer(
            allowsPlainHTTPChoice: config.vendor.allowsPlainHTTPChoice,
            usesPlainHTTP: config.usesPlainHTTP,
            coreApiCode: apiCode,
            isCoreFailure: isCoreFailure) && pendingCredential != nil && otp == nil
        draftOffersPlainHTTPRetry = offer
        if let otp {
            otpFailureStatus = prefix + reason
            draftStatus = otpFailureStatus
            promptForOTPThenReconnect(sourceName: config.displayName, failure: otp)
        } else {
            draftStatus = offer ? PlainHTTPRetryOffer.message(reason: reason) : prefix + reason
        }
        if !offer { clearPendingCredential() }
    }

    private func promptForOTPThenReconnect(sourceName: String, failure: OTPFailure?) {
        Task { [weak self] in
            guard let self else { return }
            let outcome = await OTPSession().run(
                initial: failure ?? .required,
                isValid: { true },
                willAsk: { _ in },
                ask: { [weak self] current in
                    guard let code = self?.otpPrompter?(sourceName, current), !code.isEmpty else { return nil }
                    return code
                },
                attempt: { [weak self] code in
                    self?.nativeNASOTP = code
                    self?.connectDraft()
                },
                describeFailure: { _ in "" })
            if outcome == .cancelled {
                self.draftStatus = self.otpFailureStatus + " " + ConnectionFailureText.otpRetryHint()
            }
        }
    }

    func retryDraftUsingPlainHTTP() {
        guard !draftBusy else { return }
        guard draftSource.vendor.allowsPlainHTTPChoice else { return }
        guard let credential = pendingCredential else {
            draftOffersPlainHTTPRetry = false
            draftStatus = "请重新输入密码后再试"
            return
        }
        draftOffersPlainHTTPRetry = false
        setDraftPlainHTTP(true)
        var config = draftSource
        config.usePlainHTTP = true
        config.normalizeHost()
        draftSource = config
        let attempt = beginAttempt()
        Task { await performConnect(config: config, credential: credential, attempt: attempt) }
    }

    private func clearPendingCredential() { pendingCredential = nil }

    private var pendingAuthorizationEndpoint: (host: String, port: Int)?

    private enum LoginOutcome {
        case connected
        case awaitingAuthorizeCode
    }

    func requestDraftAuthorizeCode() {
        guard AuthorizeCodeField.isInline(for: draftSource.vendor) else { return }
        connectDraft()
    }

    private func loginHandlingAuthorization(config: NASSourceConfig,
                                            provider: NASSearchProvider,
                                            credential: PendingCredential,
                                            attempt: Int) async throws -> LoginOutcome {
        try Task.checkCancellation()
        do {
            try await provider.login(account: config.username,
                                     password: credential.password,
                                     otp: credential.otp,
                                     authorizeCode: credential.authorizeCode)
            return .connected
        } catch FlashFindError.authorizationRequired(let url, let validFor, let rejected, _) {
            guard attemptStillValid(attempt) else { return .awaitingAuthorizeCode }
            draftAuthorizeCode = ""
            draftAwaitingAuthorizeCode = true
            pendingAuthorizationEndpoint = (config.hostName, config.port)
            draftStatus = ConnectionFailureText.authorizeInlinePrompt(
                sourceName: config.displayName, rejected: rejected, validFor: validFor)
            NSWorkspace.shared.open(url)
            return .awaitingAuthorizeCode
        }
    }

    private func finishLogin(config: NASSourceConfig, provider: NASSearchProvider,
                             credential: PendingCredential, attempt: Int) async {
        guard attemptStillValid(attempt) else { clearPendingCredential(); return }
        do {
            let outcome = try await loginHandlingAuthorization(config: config, provider: provider,
                                                               credential: credential, attempt: attempt)
            guard outcome == .connected else {
                clearPendingCredential()
                return
            }
            pendingAuthorizationEndpoint = nil
            clearPendingCredential()
            guard attemptStillValid(attempt) else { return }

            let shares: [String]
            do {
                shares = try await provider.loadShares()
            } catch {
                guard attemptStillValid(attempt) else { return }
                draftSession = .none
                draftConnected = false
                finishFailedAttempt(error: error, config: config, prefix: "已登录，但读取共享目录失败：",
                                    reason: ConnectionFailureText.describe(error, host: config.hostName, port: config.port))
                return
            }
            guard attemptStillValid(attempt) else { return }
            draftAvailableShares = shares
            if shares.isEmpty {
                draftStatus = "已登录，但这个账号确实没有任何共享目录。请检查账号权限。"
                draftSession = .none
                draftConnected = false
                return
            }
            let wanted = config.scopes.filter { shares.contains($0) }
            var scopes: [String] = []
            if !wanted.isEmpty {
                _ = try await provider.selectScopes(wanted); scopes = wanted
            } else if shares.count == 1 {
                _ = try await provider.selectScopes([shares[0]]); scopes = [shares[0]]
            }
            guard attemptStillValid(attempt) else { return }
            var effective = config
            effective.scopes = scopes
            draftSource = effective
            draftSession = .wizard(provider)
            draftConnected = true
            nativeNASPassword = ""
            nativeNASOTP = ""
            draftAuthorizeCode = ""
            draftAwaitingAuthorizeCode = false
            var credentialSaveFailed = false
            if effective.rememberPassword {
                SystemPromptGuard.shared.begin()
                defer {
                    SystemPromptGuard.shared.end()
                    bringPreferencesForwardAfterSystemPrompt()
                }
                do {
                    guard let secret = NASCredentialSave.pick(sessionSecret: provider.sessionSecret,
                                                              typedPassword: credential.password) else {
                        throw FlashFindError.message("核心没有返回可保存的凭据")
                    }
                    try await Task.detached {
                        try SecureStorage.save(secret, account: effective.credentialAccount,
                                               identity: effective.credentialIdentity,
                                               reason: "连接成功后保存（向导）")
                    }.value
                    CredentialStore.confirmCredentialVerified(effective.credentialAccount)
                } catch {
                    credentialSaveFailed = true
                }
            }
            draftUsesAdminAccount = provider.isManagerAccount
            let connected = scopes.isEmpty
                ? "已连接，共 \(shares.count) 个可用位置，请勾选"
                : "已连接，搜索位置：\(scopes.joined(separator: "、"))"
            draftStatus = credentialSaveFailed
                ? connected + "。密码没能写进本机凭据文件，下次重连需要重新输入。"
                : connected
        } catch {
            draftSession = .none
            draftConnected = false
            finishFailedAttempt(error: error, config: config, prefix: "登录失败：",
                                reason: ConnectionFailureText.describe(error, host: config.hostName, port: config.port))
        }
    }

    private func resetCoreSource(_ sourceID: String) async {
        await resetCore(sourceID)
    }

    func confirmDraftTrust() {
        guard let candidate = nasTrustCandidate, let sharedBridge else { return }
        guard !draftBusy else { return }
        var credential = pendingCredential
        if credential == nil, !nativeNASPassword.isEmpty {
            credential = PendingCredential(password: nativeNASPassword,
                                          otp: nativeNASOTP.isEmpty ? nil : nativeNASOTP)
            nativeNASPassword = ""
            nativeNASOTP = ""
            pendingCredential = credential
        }
        guard let credential else {
            draftStatus = "请先重新填写密码，确认证书后需要立即登录"
            return
        }
        var config = draftSource
        config.port = candidate.port
        let attempt = beginAttempt()
        beginConnectIntent(config)
        draftStatus = "正在确认证书…"
        Task {
            defer { if isCurrentAttempt(attempt) { draftBusy = false } }
            await resetCoreSource(draftSource.sourceID)
            guard attemptStillValid(attempt) else { clearPendingCredential(); return }
            let provider = makeProvider(sharedBridge, config: config, port: candidate.port)
            do {
                _ = try await provider.confirmTrust(candidateID: candidate.candidateID,
                                                    sha256: candidate.sha256,
                                                    allowExpired: candidate.expired)
                guard attemptStillValid(attempt) else { clearPendingCredential(); return }
                config.certificateSHA256 = candidate.sha256
                config.allowExpiredCertificate = candidate.expired
                draftSource = config
                if let index = nasSources.firstIndex(where: { $0.id == config.id }) {
                    nasSources[index].certificateSHA256 = candidate.sha256
                    nasSources[index].allowExpiredCertificate = candidate.expired
                    persistSources()
                }
                nasTrustCandidate = nil
                draftStatus = "证书已确认，正在登录…"
                await finishLogin(config: config, provider: provider, credential: credential, attempt: attempt)
            } catch {
                guard attemptStillValid(attempt) else { clearPendingCredential(); return }
                clearPendingCredential()
                draftStatus = "证书确认失败：" + ConnectionFailureText.describe(
                    error, host: candidate.host, port: candidate.port)
            }
        }
    }

    func rejectDraftTrust() {
        nasTrustCandidate = nil
        clearPendingCredential()
        draftStatus = "已取消，请确认此 NAS 的地址后再试"
    }

    func loadPreviewWizardDraftIfRequested() {
        guard AppEnvironment.isPreview,
              ProcessInfo.processInfo.environment["FF_UI_WIZARD"] == "1" else { return }
        let raw = ProcessInfo.processInfo.environment["FF_UI_WIZARD_SHARES"]
        let pool = ["/Android", "/Android TV", "/IOS", "/MacOS", "/Other",
                    "/Switch", "/UTM", "/Windows", "/工具", "/影音",
                    "/照片", "/文档", "/归档", "/共享", "/备份"]
        let shares: [String]
        if raw == "whole" {
            shares = [NASScopeLabel.wholeRoot]
        } else {
            let count = raw.flatMap(Int.init).map { max(1, min($0, 30)) } ?? 9
            shares = Array(pool.prefix(count))
        }
        draftAvailableShares = shares
        draftSource.scopes = shares
        draftSource.scopes.sort()
        draftConnected = true
        draftStatus = "已连接，可以搜索了"
        previewDraftLoaded = true
    }

    private var previewDraftLoaded = false

    func loadPreviewSavedSourcesIfRequested() {
        guard AppEnvironment.isPreview, !previewSavedSourcesLoaded else { return }
        if ProcessInfo.processInfo.environment["FF_UI_DEMO"] == "1" {
            previewSavedSourcesLoaded = true
            nasSources = AppEnvironment.demoSourceSpecs.map { spec in
                var source = NASSourceConfig(id: spec.id, name: spec.name, host: spec.host,
                                             port: 5001, username: "demo", scopes: spec.scopes)
                source.vendor = spec.vendor
                source.enabled = true
                return source
            }
            return
        }
        guard let raw = ProcessInfo.processInfo.environment["FF_UI_SOURCES"],
              let count = Int(raw), count > 0 else { return }
        previewSavedSourcesLoaded = true
        let shares = ["/Book", "/Photo", "/Video", "/Project", "/Music"]
        var made: [NASSourceConfig] = []
        for index in 0..<min(count, 8) {
            var source = NASSourceConfig(
                id: "preview-source-\(index)",
                name: index == 0 ? "客厅 NAS" : "",
                host: "192.0.2.\(10 + index)",
                port: 5001,
                username: "demo",
                scopes: shares)
            source.vendor = .synology
            source.enabled = true
            made.append(source)
        }
        nasSources = made
    }

    private var previewSavedSourcesLoaded = false

    func toggleDraftScope(_ scope: String) {
        guard mayEditDraftScopes() else { return }
        var scopes = draftSource.scopes
        if scopes.contains(scope) { scopes.removeAll { $0 == scope } } else { scopes.append(scope) }
        scopes.sort()
        applyDraftScopes(scopes)
    }

    func selectAllDraftScopes() {
        guard mayEditDraftScopes() else { return }
        applyDraftScopes(ScopeBulkSelection.selectAll(available: draftAvailableShares))
    }

    func clearAllDraftScopes() {
        guard mayEditDraftScopes() else { return }
        applyDraftScopes(ScopeBulkSelection.clearAll())
    }

    private func mayEditDraftScopes() -> Bool {
        if previewDraftLoaded { return true }
        guard draftSession.canEditScopes else { draftStatus = "请先完成连接"; return false }
        guard !draftSettling else { draftStatus = "正在读取这台 NAS 的当前搜索位置…"; return false }
        return true
    }

    private func applyDraftScopes(_ scopes: [String]) {
        draftSource.scopes = scopes
        if previewDraftLoaded {
            draftStatus = scopes.isEmpty
                ? "还没选搜索位置。至少要勾一个目录才能保存。"
                : "已选择 \(scopes.count) 个搜索位置"
            return
        }
        scopeSelectionSequence += 1
        pendingScopeTarget = scopes
        guard !scopeRequestInFlight else { return }
        draftBusy = true
        Task { await drainScopeRequests() }
    }

    var offersBulkDraftScopeSelection: Bool {
        ScopeBulkSelection.isOffered(available: draftAvailableShares)
    }

    var canSelectAllDraftScopes: Bool {
        ScopeBulkSelection.canSelectAll(available: draftAvailableShares,
                                        selected: draftSource.scopes)
    }

    var canClearAllDraftScopes: Bool {
        ScopeBulkSelection.canClearAll(available: draftAvailableShares,
                                       selected: draftSource.scopes)
    }

    private var scopeSelectionSequence = 0
    private var scopeRequestInFlight = false
    private var pendingScopeTarget: [String]?

    private func drainScopeRequests() async {
        scopeRequestInFlight = true
        defer { scopeRequestInFlight = false; draftBusy = false }
        while let target = pendingScopeTarget {
            pendingScopeTarget = nil
            let request = scopeSelectionSequence
            if target.isEmpty {
                guard request == scopeSelectionSequence else { continue }
                draftStatus = "还没选搜索位置。至少要勾一个目录才能保存。"
                continue
            }
            do {
                if try await draftSession.provider?.selectScopes(target) == true {
                    guard request == scopeSelectionSequence else { continue }
                    draftStatus = target.count == 1
                        ? "搜索位置：\(target[0])"
                        : "已选择 \(target.count) 个搜索位置"
                } else if request == scopeSelectionSequence {
                    draftStatus = "所选位置未通过共享准入校验"
                }
            } catch {
                if request == scopeSelectionSequence {
                    draftStatus = "无法使用所选位置：" + OpenFailureText.describe(error)
                }
            }
        }
    }

    @discardableResult
    func commitDraft() async -> Bool {
        guard !draftSettling else {
            draftStatus = "正在读取这台 NAS 的当前搜索位置，请稍候再保存"
            return false
        }
        guard !draftBusy else {
            draftStatus = "正在处理上一次操作，请稍候再保存"
            return false
        }
        if let message = draftValidationMessage() { draftStatus = message; return false }
        let session = draftSession
        let target = draftSource.scopes
        let committedDraft = draftSource
        let generation = draftGeneration
        if let provider = session.provider {
            if session.disconnectsOnTeardown,
               let token = connectToken, !connectIntent.isCurrent(token) {
                draftSession = .none
                draftConnected = false
                draftStatus = "已断开，需要时请重新连接"
                return false
            }
            draftBusy = true
            defer { if draftGeneration == generation { draftBusy = false } }
            if let failure = await session.bindScopesForCommit(target) {
                guard draftGeneration == generation else { return false }
                draftStatus = failure
                return false
            }
            guard WizardDraftDecision.mayCommit(generation: generation,
                                                currentGeneration: draftGeneration,
                                                draftStillMatchesCommitted: draftSession.provider === provider) else {
                return false
            }
            guard WizardDraftDecision.mayCommit(generation: generation,
                                                currentGeneration: draftGeneration,
                                                draftStillMatchesCommitted: draftSource == committedDraft) else {
                draftStatus = "编辑内容已变化，请重新保存"
                return false
            }
        }
        guard saveDraft(rebuildProviders: false) else { return false }
        if let provider = session.provider {
            if session.disconnectsOnTeardown { installProvider(provider) }
            setSourceStatus(draftSource.id) {
                $0.health = provider.ready ? .ready : .offline
                $0.needsOTP = false
                let scopes = provider.config.scopes
                $0.message = provider.ready && !scopes.isEmpty
                    ? "搜索位置：\(scopes.joined(separator: "、"))"
                    : "已连接，请选择搜索位置"
                $0.selectedScope = scopes.joined(separator: "、")
                $0.availableShares = provider.availableShares
                $0.discoveredPort = provider.resolvedPort
            }
            if provider.ready { ensureNASSearchEnabled() }
        }
        draftSession = .none
        draftConnected = false
        draftGeneration += 1
        changedQuery()
        return true
    }

    func disconnectDraft() {
        let session = draftSession
        draftSession = .none
        draftGeneration += 1
        draftSettling = false
        if let provider = session.provider {
            if session.isBorrowed {
                setSourceStatus(provider.config.id) {
                    $0.health = .offline
                    $0.message = "已断开，配置已保留"
                    $0.requiredAction = .retry
                    $0.needsOTP = false
                }
            }
            Task { await provider.disconnect() }
        }
        clearPendingCredential()
        nativeNASPassword = ""
        nativeNASOTP = ""
        draftConnected = false
        draftStatus = "已断开"
    }

    private func endDraftInput() { cancelDraft() }

    func cancelDraft() {
        attemptGate.invalidate()
        scopeSelectionSequence += 1
        pendingScopeTarget = nil
        draftGeneration += 1
        draftSettling = false
        let session = draftSession
        draftSession = .none
        if let provider = session.provider {
            let sourceID = session.provider?.config.id ?? draftSource.id
            let persisted = nasSources.first { $0.id == sourceID }?.scopes ?? []
            let ticket = provider.beginTeardown()
            draftTeardownTask = Task { [weak self] in
                defer { provider.endTeardown() }
                guard let note = await session.release(persistedScopes: persisted, ticket: ticket) else { return }
                self?.setSourceStatus(sourceID) { $0.message = note }
            }
        }
        clearPendingCredential()
        nativeNASPassword = ""
        nativeNASOTP = ""
        draftAuthorizeCode = ""
        draftAwaitingAuthorizeCode = false
        pendingAuthorizationEndpoint = nil
        nasTrustCandidate = nil
        draftAvailableShares = []
        draftConnected = false
        draftBusy = false
        draftStatus = ""
        draftOriginalEndpoint = nil
        draftOffersPlainHTTPRetry = false
    }

    func openReconnectWizard(_ id: String, reason: String) {
        guard nasSources.contains(where: { $0.id == id }) else { return }
        editSource(id)
        draftStatus = reason
    }
}
