import Foundation

@MainActor public final class NASSearchProvider: SearchProvider {
    public private(set) var source: SearchSource
    public let bridge: any MyNASBridgeTransport
    public private(set) var ready = false
    public var queryBudgetMs = 60_000
    public var requestBudgetMs = 30_000

    public private(set) var config: NASSourceConfig
    public private(set) var resolvedPort: Int
    public var availableShares: [String] = []

    internal nonisolated var locatorSnapshot: NASLocator {
        get { locatorBox.snapshot }
        set { locatorBox.snapshot = newValue }
    }
    private let locatorBox = LockedBox<NASLocator>(.empty)

    private let now: () -> Date
    private var discovered = false
    private var connectedGeneration = 0
    private var activeMachine: SearchSessionMachine?
    private var active: UUID? { activeMachine?.session.queryID }
    private var activeOwner: SearchOwner = .ui
    private var completedQueryID: UUID?
    private var pendingOwner: SearchOwner?
    private var activeEmit: (@MainActor (ProviderEvent) -> Void)?
    private var activeEmitQueryID: UUID?
    public private(set) var lastSessionTrail: [String] = []
    public private(set) var lastSessionRejected: [RejectedTransition] = []
    private var degradedUntil: Date?
    private var failures = 0
    private var malformedSeen = false
    private var retryInFlight = false
    private var sessionClosed = false
    private var sessionEpoch: UInt64 = 0
    private var autoReconnectInFlight = false

    private let scopeMutations = ScopeMutationGate()

    public var hasScopeMutationInFlight: Bool { scopeMutations.isPending }
    public var scopeMutationWaiterCount: Int { scopeMutations.waiterCount }

    public func drainScopeMutations() async { await scopeMutations.drain() }

    @discardableResult
    public func beginScopeTeardown() -> Int { scopeMutations.sequence }

    public func hasScopeMutationNewer(than ticket: Int) -> Bool { scopeMutations.sequence > ticket }

    private let teardown = TeardownGate()

    public var hasPendingTeardown: Bool { teardown.isPending }
    public var hasTeardownWaiters: Bool { teardown.hasWaiters }

    @discardableResult
    public func beginTeardown() -> Int {
        teardown.begin()
        return scopeMutations.sequence
    }

    public func endTeardown() { teardown.end() }

    public func drainTeardown() async { await teardown.drain() }

    @discardableResult
    private func beginScopeMutation() -> Int { scopeMutations.begin() }
    private func endScopeMutation() { scopeMutations.end() }

    public var onConnectionEvent: (([String: Any]) -> Void)?
    public var autoReconnect: ((NASSearchProvider) async -> Bool)?
    public static let autoReconnectCooldown: TimeInterval = 10
    private var lastAutoReconnectAt: Date?
    private var autoReconnectCount = 0
    public var mountService: SMBMountService?
    public private(set) var isManagerAccount = false

    public private(set) var sessionSecret: String?

    public private(set) var webFileURL: URL?

    public private(set) var deviceAccount: String?

    public private(set) var deviceSmbShareCount: Int?

    public init(bridge: any MyNASBridgeTransport, config: NASSourceConfig, port: Int, now: @escaping () -> Date = Date.init) {
        self.bridge = bridge
        self.config = config
        self.resolvedPort = port > 0 ? port : config.port
        self.now = now
        source = SearchSource(id: config.sourceID, name: config.displayName, type: .nas, displayName: config.displayName)
        locatorSnapshot = Self.makeLocator(sourceID: source.id, config: config)
    }

    private static func makeLocator(sourceID: String, config: NASSourceConfig,
                                    deviceAccount: String? = nil) -> NASLocator {
        let prefixes = config.scopes.map { $0.hasSuffix("/") ? $0 : $0 + "/" }
        let smbUser = config.smbUsername.flatMap { $0.isEmpty ? nil : $0 }
            ?? (config.username.isEmpty ? nil : config.username)
            ?? deviceAccount
        return NASLocator(sourceID: sourceID, host: config.hostName,
                          shares: Set(config.scopes.map { String($0.dropFirst()) }),
                          scopePrefixes: prefixes, preferredSMBUser: smbUser,
                          exposesSMBShares: config.vendor.exposesSMBShares,
                          smbSharesFromDevice: config.vendor == .fnos)
    }

    public func updateConfig(_ newValue: NASSourceConfig) {
        config = newValue
        locatorSnapshot = Self.makeLocator(sourceID: source.id, config: newValue,
                                           deviceAccount: deviceAccount)
    }

    public func updateDisplayName(_ name: String) {
        var updated = config
        updated.name = name
        guard updated != config else { return }
        updateConfig(updated)
        source = SearchSource(id: updated.sourceID, name: updated.displayName,
                              type: .nas, displayName: updated.displayName)
    }

    public var endpoint: String {
        let scheme = config.usesPlainHTTP ? "http" : "https"
        return "\(scheme)://\(config.hostName):\(resolvedPort)\(config.effectiveBasePath)"
    }

    private var connectionFields: [String: Any] {
        var fields: [String: Any] = ["mode": "live", "endpoint": endpoint,
                                     "vendor": config.vendor.rawValue,
                                     "trust": ["mode": "sourcePin"],
                                     "requestBudgetMs": requestBudgetMs, "queryBudgetMs": queryBudgetMs,
                                     "sourceName": config.displayName]
        if config.vendor != .synology {
            fields["trust"] = ["mode": "system"]
            fields["allowInsecureHTTP"] = config.usesPlainHTTP
        }
        if !config.scopes.isEmpty { fields["scopes"] = config.scopes }
        return fields
    }

    @discardableResult
    public func discover() async throws -> [String: Any] {
        if discovered { return ["event": "capabilities"] }
        let response = try await bridge.command("discover", sourceID: source.id, fields: connectionFields)
        discovered = response["event"] as? String == "capabilities"
        return response
    }

    public func confirmTrust(candidateID: String, sha256: String, allowExpired: Bool) async throws -> [String: Any] {
        var fields = connectionFields
        fields["candidateID"] = candidateID; fields["sha256"] = sha256
        fields["userConfirmed"] = true; fields["allowExpired"] = allowExpired
        let response = try await bridge.command("confirmTrust", sourceID: source.id, fields: fields)
        discovered = response["event"] as? String == "capabilities" || (response["event"] as? String == "trustState")
        return response
    }

    public func login(account: String, password: String, otp: String? = nil,
                      authorizeCode: String? = nil, optionalScopes: [String]? = nil) async throws {
        let epoch = sessionEpoch
        var fields: [String: Any] = ["account": account, "password": password]
        if let otp { fields["otp"] = otp }
        if let authorizeCode { fields["authorizeCode"] = authorizeCode }
        if let optionalScopes { fields["optionalScopes"] = optionalScopes }
        let result = try await bridge.command("login", sourceID: source.id, fields: fields)
        if result["event"] as? String == "authChallenge" {
            guard let raw = result["authorizationUrl"] as? String,
                  let url = URL(string: raw) else {
                throw FlashFindError.message("核心没有给出可用的授权地址")
            }
            let validForMs = result["validForMs"] as? Int ?? 300_000
            var scopes: [NASAuthorizationScope] = []
            if let rawScopes = result["scopes"] as? [[String: Any]] {
                scopes = rawScopes.compactMap { item in
                    guard let id = item["id"] as? String,
                          let label = item["label"] as? String else { return nil }
                    return NASAuthorizationScope(id: id, label: label,
                                                 required: (item["required"] as? Bool) ?? false)
                }
            }
            throw FlashFindError.authorizationRequired(
                url: url,
                validFor: TimeInterval(validForMs) / 1000,
                rejected: (result["rejected"] as? Bool) ?? false,
                scopes: scopes
            )
        }
        guard let state = result["state"] as? String, state == "scopeReady" || state == "authenticated" else {
            throw FlashFindError.message("登录未成功")
        }
        guard epoch == sessionEpoch else { return }
        if !autoReconnectInFlight { sessionClosed = false }
        isManagerAccount = (result["isManager"] as? Bool) ?? false
        let secret = result["sessionSecret"] as? String
        sessionSecret = (secret?.isEmpty == false) ? secret : nil
        if let account = result["signedInAccount"] as? String, !account.isEmpty,
           account != deviceAccount {
            deviceAccount = account
            locatorSnapshot = Self.makeLocator(sourceID: source.id, config: config,
                                               deviceAccount: account)
        }
        if let count = result["smbShareCount"] as? Int {
            deviceSmbShareCount = count
        }
        if let web = result["webFileURL"] as? String, let url = URL(string: web),
           url.scheme == "http" || url.scheme == "https" {
            webFileURL = url
        } else {
            webFileURL = nil
        }
        markReadyOnCurrentCore(state == "scopeReady")
    }

    private func markReadyOnCurrentCore(_ value: Bool) {
        guard value else { ready = false; return }
        guard !sessionClosed, !autoReconnectInFlight else { return }
        ready = true
        connectedGeneration = bridge.processGeneration
    }

    public var needsReconnectAfterCoreRestart: Bool {
        ready && bridge.processGeneration != connectedGeneration
    }

    public func loadShares() async throws -> [String] {
        let result = try await bridge.command("listShares", sourceID: source.id)
        availableShares = Self.decodeShares(result["shares"])
        return availableShares
    }

    static func decodeShares(_ raw: Any?) -> [String] {
        if let plain = raw as? [String] { return plain }
        if let objects = raw as? [[String: Any]] {
            return objects.compactMap { ($0["path"] as? String) ?? ($0["name"] as? String) }
        }
        return []
    }

    @discardableResult
    public func selectScopes(_ scopes: [String]) async throws -> Bool {
        guard !scopes.isEmpty else { return false }
        let sequence = beginScopeMutation()
        defer { endScopeMutation() }
        let epoch = sessionEpoch
        let result = try await bridge.command("selectScope", sourceID: source.id, fields: ["scopes": scopes])
        guard result["state"] as? String == "scopeReady" else { return false }
        guard epoch == sessionEpoch else { return false }
        guard sequence == scopeMutations.sequence else { return true }
        if !autoReconnectInFlight { sessionClosed = false }
        config.scopes = scopes
        locatorSnapshot = Self.makeLocator(sourceID: source.id, config: config)
        markReadyOnCurrentCore(true)
        return true
    }

    @discardableResult
    public func selectScope(_ scope: String) async throws -> Bool {
        try await selectScopes([scope])
    }

    public func disconnect() async {
        if let machine = activeMachine {
            machine.forceTerminal(machine.state.holdsRemoteTask ? .orphaned : .cancelled)
            recordTrail(of: machine)
            if let emit = activeEmit, activeEmitQueryID == machine.session.queryID {
                emit(ProviderEvent(queryID: machine.session.queryID, sourceID: source.id,
                                   state: .cancelled,
                                   message: "\(config.displayName)：已断开，本次搜索已取消"))
            }
        }
        activeMachine = nil
        activeEmit = nil; activeEmitQueryID = nil
        sessionEpoch &+= 1
        sessionClosed = true
        resetConnectionState()
        _ = try? await bridge.command("disconnect", sourceID: source.id)
    }

    private func resetConnectionState() {
        ready = false
        discovered = false
        availableShares = []
    }

    private func recordTrail(of machine: SearchSessionMachine) {
        lastSessionTrail = machine.trail
        lastSessionRejected = machine.rejected
    }

    func acceptsLateMetadata(for queryID: UUID) -> Bool {
        if active == queryID { return true }
        return completedQueryID == queryID
    }

    public func cancel(queryID: UUID) {
        guard let machine = activeMachine, machine.session.queryID == queryID else { return }
        let alreadyTerminal = machine.isTerminal
        machine.forceTerminal(machine.state.holdsRemoteTask ? .orphaned : .cancelled)
        recordTrail(of: machine)
        if !alreadyTerminal, let emit = activeEmit, activeEmitQueryID == queryID {
            emit(ProviderEvent(queryID: queryID, sourceID: source.id, state: .cancelled))
        }
        activeMachine = nil
        activeEmit = nil; activeEmitQueryID = nil
        Task { _ = try? await bridge.command("cancel", sourceID: source.id, queryID: queryID.uuidString) }
    }

    public func search(_ text: String, queryID: UUID, owner: SearchOwner,
                       emit: @escaping @MainActor (ProviderEvent) -> Void) async {
        await search(text, queryID: queryID, owner: owner, rootLimit: nil, emit: emit)
    }

    public func search(_ text: String, queryID: UUID, owner: SearchOwner,
                       rootLimit: SearchRootLimit?,
                       emit: @escaping @MainActor (ProviderEvent) -> Void) async {
        if let running = activeMachine, running.session.queryID != queryID, activeOwner != owner {
            FileHandle.standardError.write(Data(
                "[nasuser] owner-invariant-violation source=\(source.id) running=\(activeOwner.label) incoming=\(owner.label)\n".utf8))
            emit(ProviderEvent(queryID: queryID, sourceID: source.id, state: .failed,
                               message: "\(config.displayName)：这个来源正在被另一个调用方搜索，请稍后重试"))
            return
        }
        pendingOwner = owner
        defer { pendingOwner = nil }
        let effectiveRoots: [String]? = {
            guard let limit = rootLimit, limit.sourceID == source.id else { return nil }
            let granted = Set(config.scopes)
            let usable = limit.roots.filter { granted.contains($0) }
            return usable.isEmpty ? nil : usable
        }()
        await search(text, queryID: queryID, rootLimit: effectiveRoots.map { SearchRootLimit(sourceID: source.id, roots: $0) }, emit: emit)
    }

    private func attemptAutoReconnect() async -> Bool {
        guard let autoReconnect else { return false }
        let policy = NASReconnectPolicy(cooldown: Self.autoReconnectCooldown)
        guard policy.mayAttempt(sessionClosed: sessionClosed, hasReconnectHook: true,
                                lastAttemptAt: lastAutoReconnectAt, now: now()) else { return false }
        resetConnectionState()
        lastAutoReconnectAt = now()
        autoReconnectCount += 1
        let epoch = sessionEpoch
        autoReconnectInFlight = true
        let recovered = await autoReconnect(self)
        autoReconnectInFlight = false
        if sessionClosed || sessionEpoch != epoch {
            sessionClosed = true
            resetConnectionState()
            return false
        }
        if recovered {
            ready = true
            connectedGeneration = bridge.processGeneration
            failures = 0; degradedUntil = nil; malformedSeen = false
        }
        return recovered
    }

    public func search(_ text: String, queryID: UUID, emit: @escaping @MainActor (ProviderEvent) -> Void) async {
        await search(text, queryID: queryID, rootLimit: nil, emit: emit)
    }

    public func search(_ text: String, queryID: UUID, rootLimit: SearchRootLimit?,
                       emit: @escaping @MainActor (ProviderEvent) -> Void) async {
        guard NASQueryPolicy.accepted(text) else {
            emit(ProviderEvent(queryID: queryID, sourceID: source.id, state: .blocked,
                               message: "继续输入以搜索 \(config.displayName)"))
            return
        }
        let parsed = SearchQueryParser.parse(text)
        let pattern = parsed.keywords.isEmpty && parsed.hasFormatFilter ? "*" : parsed.keywords
        if needsReconnectAfterCoreRestart {
            if await attemptAutoReconnect() {
                guard !sessionClosed else {
                    emit(ProviderEvent(queryID: queryID, sourceID: source.id, state: .failed,
                                       message: "\(config.displayName) 已断开"))
                    return
                }
                onConnectionEvent?(["event": "coreRestartedAutoRecovered", "sourceID": source.id])
            } else {
                resetConnectionState()
                connectedGeneration = bridge.processGeneration
                onConnectionEvent?(["event": "coreRestarted", "sourceID": source.id])
                emit(ProviderEvent(queryID: queryID, sourceID: source.id, state: .failed,
                                   message: "搜索核心已重启，\(config.displayName) 需要重新连接"))
                return
            }
        }
        guard ready, !config.scope.isEmpty, !sessionClosed else {
            emit(ProviderEvent(queryID: queryID, sourceID: source.id, state: .failed,
                               message: sessionClosed ? "\(config.displayName) 已断开" : "\(config.displayName) 尚未连接"))
            return
        }
        if let until = degradedUntil, until > now() {
            emit(ProviderEvent(queryID: queryID, sourceID: source.id, state: .degraded, message: "\(config.displayName) 暂时不可用，请稍后重试")); return
        }
        if degradedUntil != nil && retryInFlight {
            emit(ProviderEvent(queryID: queryID, sourceID: source.id, state: .degraded, message: "正在等待 \(config.displayName) 重试完成")); return
        }
        if let running = activeMachine, running.session.queryID != queryID,
           activeOwner == (pendingOwner ?? .ui) {
            let superseded = running.session.queryID
            running.forceTerminal(running.state.holdsRemoteTask ? .orphaned : .cancelled)
            recordTrail(of: running)
            cancel(queryID: superseded)
            emit(ProviderEvent(queryID: superseded, sourceID: source.id, state: .cancelled, message: "已被新搜索取代"))
        }
        let machine = SearchSessionMachine(session: SearchSession(queryID: queryID, sourceID: source.id,
                                                                 attempt: 1 + autoReconnectCount))
        activeMachine = machine
        activeOwner = pendingOwner ?? .ui
        completedQueryID = nil
        activeEmit = emit; activeEmitQueryID = queryID
        retryInFlight = true
        machine.transition(to: .starting)
        defer {
            retryInFlight = false
            if !machine.isTerminal {
                machine.forceTerminal(machine.state.holdsRemoteTask ? .orphaned : .failed)
            }
            recordTrail(of: machine)
            if activeMachine === machine {
                activeMachine = nil
                completedQueryID = queryID
            }
            if activeEmitQueryID == queryID { activeEmit = nil; activeEmitQueryID = nil }
        }
        emit(ProviderEvent(queryID: queryID, sourceID: source.id, state: .searching))
        var count = 0
        var terminalState: ProviderSearchState?
        var terminalIncomplete = false
        do {
            var fields: [String: Any] = ["query": pattern, "queryBudgetMs": queryBudgetMs]
            if let rootLimit, !rootLimit.roots.isEmpty {
                fields["roots"] = rootLimit.roots
            }
            let response = try await bridge.command("search", sourceID: source.id, queryID: queryID.uuidString,
                                                    fields: fields) { [weak self] message in
                guard let self, self.active == queryID, message["queryID"] as? String == queryID.uuidString,
                      message["sourceID"] as? String == self.source.id, message["event"] as? String == "batch" else { return }
                let rows = (message["files"] as? [[String: Any]] ?? []).compactMap { self.result($0, query: parsed.keywords) }
                    .filter { parsed.matches($0.name) }
                count += rows.count
                self.activeMachine?.transition(to: .fetching)
                emit(ProviderEvent(queryID: queryID, sourceID: self.source.id, results: rows, state: .searching))
                Task { [weak self] in
                    guard let self else { return }
                    let exposesSMB = self.config.vendor.exposesSMBShares
                    guard exposesSMB else { return }
                    let resolved = await Task.detached(priority: .utility) { [self] () -> [SearchResult] in
                        let candidates = self.mountCandidates()
                        guard !candidates.isEmpty else { return [] }
                        return Self.localizedRows(rows, mounts: candidates,
                                                  exposesSMBShares: exposesSMB,
                                                  resolve: { try self.resolve($0, in: candidates) })
                    }.value
                    guard self.acceptsLateMetadata(for: queryID), !resolved.isEmpty else { return }
                    emit(ProviderEvent(queryID: queryID, sourceID: self.source.id, results: resolved,
                                       state: terminalState ?? .searching,
                                       resultsIncomplete: terminalIncomplete,
                                       isMetadataUpdate: true))
                }
            }
            guard active == queryID, !Task.isCancelled else { return }
            machine.transition(to: .stopping)
            machine.transition(to: .cleaning)
            let rawState = response["resultState"] as? String
            let state = ProviderSearchState.fromCore(rawState)
            terminalState = state
            terminalIncomplete = (response["isComplete"] as? Bool) == false
            let errorBody = response["error"] as? [String: Any]
            let error = errorBody?["kind"] as? String
            let apiCode = (errorBody?["apiCode"] as? NSNumber)?.intValue
            let reason = errorBody?["reason"] as? String
            let partialNote = response["partialNote"] as? String
            let failedRoots = response["failedRoots"] as? [String] ?? []
            switch state {
            case .timedOut:
                failures += 1; degradedUntil = now().addingTimeInterval(15)
            case .needsAuth:
                ready = false
                failures += 1
                if failures >= 2 { degradedUntil = now().addingTimeInterval(15) }
            case .failed:
                failures += 1; malformedSeen = malformedSeen || error == "ProtocolViolation" || error == "DirectoryUnstable"
                if failures >= 2 || malformedSeen { degradedUntil = now().addingTimeInterval(15) }
            case .completed:
                if count == 0 && malformedSeen && failures > 0 {
                    degradedUntil = now().addingTimeInterval(15)
                    machine.forceTerminal(.finished)
                    emit(ProviderEvent(queryID: queryID, sourceID: source.id, state: .degraded, message: "此前 API 异常后出现空结果，完整性待复核")); return
                }
                failures = 0; degradedUntil = nil; malformedSeen = false
            case .truncated, .limitedTraversal:
                failures = 0; degradedUntil = nil; malformedSeen = false
            case .deviceBusy:
                failures += 1
                if failures >= 2 { degradedUntil = now().addingTimeInterval(15) }
            case .cancelled, .searching, .degraded, .blocked:
                break
            }
            if error == "NeedsAuth" || error == "SessionExpired" { ready = false }
            let cleanupState = response["cleanupState"] as? String
            machine.forceTerminal(SearchSessionState.terminal(providerState: state, cleanupState: cleanupState))
            let unparsed = (response["unparsedCount"] as? NSNumber)?.intValue ?? 0
            let duplicates = (response["duplicateCount"] as? NSNumber)?.intValue ?? 0
            emit(ProviderEvent(queryID: queryID, sourceID: source.id, state: state,
                               message: failureMessage(state: state, kind: error, apiCode: apiCode, reason: reason)
                                        ?? partialNote
                                        ?? skippedNote(unparsed: unparsed, duplicates: duplicates),
                               resultsIncomplete: terminalIncomplete || !failedRoots.isEmpty,
                               reportedTotal: response["reportedTotal"] as? Int,
                               cleanupState: cleanupState))
        } catch {
            guard active == queryID else { return }
            machine.forceTerminal(machine.state.holdsRemoteTask ? .orphaned : .failed)
            failures += 1
            if failures >= 2 { degradedUntil = now().addingTimeInterval(15) }
            emit(ProviderEvent(queryID: queryID, sourceID: source.id, state: .failed,
                               message: "\(config.displayName)：搜索没有完成——\(error.localizedDescription)"))
        }
    }

    nonisolated static func localizedRows(_ rows: [SearchResult],
                                          mounts: [SMBMountCandidate],
                                          exposesSMBShares: Bool,
                                          deadline: TimeInterval = 3,
                                          resolve: (SearchResult) throws -> URL) -> [SearchResult] {
        guard exposesSMBShares, !mounts.isEmpty else { return [] }
        let expiresAt = ProcessInfo.processInfo.systemUptime + deadline
        var checked = [SearchResult]()
        for var row in rows {
            if ProcessInfo.processInfo.systemUptime > expiresAt || Task.isCancelled { break }
            guard !row.hasWebOpenTarget else { continue }
            if let url = try? resolve(row) {
                row.localURL = url; row.openTarget = .mountedFile(url); row.canOpen = true
                checked.append(row)
            }
        }
        return checked
    }
}
