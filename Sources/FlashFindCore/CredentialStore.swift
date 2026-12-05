import Foundation

public enum CredentialStore {

    private static let lock = NSLock()
    private static var backend: SecretStore = InMemorySecretStore()

    private static var plaintextArchive: FileSecretStore?

    public static func install(_ store: SecretStore, plaintextSource: FileSecretStore? = nil) {
        lock.lock()
        backend = store
        plaintextArchive = plaintextSource
        lock.unlock()
    }

    public static func useDirectory(_ url: URL?) {
        let file = FileSecretStore(directory: url)
        install(file, plaintextSource: file)
    }

    public static var backendName: String {
        lock.lock(); defer { lock.unlock() }
        switch backend {
        case is FileSecretStore: return "file"
        case is KeychainSecretStore: return "keychain"
        default: return "inMemory"
        }
    }

    public static var fileURL: URL {
        lock.lock(); defer { lock.unlock() }
        if let file = backend as? FileSecretStore { return file.fileURL }
        return FileSecretStore.defaultDirectory.appendingPathComponent("credentials.json")
    }

    public static var vaultNeedsUnlock: Bool {
        lock.lock(); let store = backend; lock.unlock()
        return !store.isVaultPrimed
    }

    @discardableResult
    public static func unlockVaultForStartup() -> Bool {
        lock.lock(); let store = backend; lock.unlock()
        return store.primeVaultCache()
    }

    public struct Mutation: Sendable, Equatable {
        public enum Operation: String, Sendable { case save, delete }
        public let operation: Operation

        public let sourceKey: String
        public let storedCount: Int
        public let reason: String
    }

    public static var onMutation: ((Mutation) -> Void)?

    public static var onInteractiveRead: (() -> Void)?

    public static func sourceKey(_ account: String) -> String {
        for prefix in [CredentialAccount.sourcePrefix, CredentialAccount.profilePrefix]
        where account.hasPrefix(prefix) {
            return String(account.dropFirst(prefix.count))
        }
        return account
    }

    public static func save(_ value: String, account: String,
                            identity: CredentialIdentity? = nil,
                            reason: String = "未标注") throws {
        guard !account.isEmpty else { throw CredentialStoreError.invalidAccount }
        lock.lock(); let store = backend; lock.unlock()
        let payload = identity.map { CredentialEnvelope.wrap(value, identity: $0) } ?? value
        try store.save(payload, account: account)
        report(.init(operation: .save, sourceKey: sourceKey(account),
                     storedCount: count(after: store), reason: reason))
    }

    public static func read(account: String, identity: CredentialIdentity? = nil,
                            allowInteraction: Bool = false) -> String? {
        guard !account.isEmpty else { return nil }

        defer { if allowInteraction { onInteractiveRead?() } }
        lock.lock(); let store = backend; lock.unlock()
        var value = store.read(account: account, allowInteraction: allowInteraction)
        if value == nil, allowInteraction, store is KeychainSecretStore,
           store.unreadableReason == nil {

            migrateLegacyPlaintext()
            guard store.unreadableReason == nil else { return nil }
            consolidateIntoVault(accounts: [account])
            migrateKeychainTier(accounts: [account])
            value = store.read(account: account, allowInteraction: true)
        }
        guard let raw = value, !raw.isEmpty else { return nil }
        guard let identity else { return raw }
        return CredentialEnvelope.unwrap(raw, identity: identity)
    }

    @discardableResult
    public static func delete(account: String, reason: String = "未标注") -> Bool {
        lock.lock(); let store = backend; lock.unlock()

        let existed = store.existsForAudit(account)
        let removed = store.delete(account: account)
        if removed && (existed ?? false) {
            report(.init(operation: .delete, sourceKey: sourceKey(account),
                         storedCount: count(after: store), reason: reason))
        }
        return removed
    }

    public static var storedAccountCount: Int {
        lock.lock(); defer { lock.unlock() }
        return backend.auditableAccounts()?.count ?? 0
    }

    public static var currentProblem: CredentialStoreProblem? {
        lock.lock(); defer { lock.unlock() }
        return backend.unreadableReason
    }

    @discardableResult
    public static func applyRememberPassword(_ remember: Bool, config: NASSourceConfig) -> Bool {
        guard !remember else { return false }
        return delete(account: config.credentialAccount,
                      reason: "用户关掉了「记住这台 NAS 的密码」")
    }

    @discardableResult
    public static func removeSource(_ config: NASSourceConfig) -> Bool {
        delete(account: config.credentialAccount, reason: "来源已被用户移除")
    }

    @discardableResult
    public static func migrateLegacyPlaintext() -> CredentialMigration.Report {
        lock.lock()
        let store = backend
        let archive = plaintextArchive ?? (store as? FileSecretStore)
        lock.unlock()
        guard let source = archive, !source.allAccounts().isEmpty else { return .init() }

        if let file = store as? FileSecretStore, file === source { return .init() }
        return CredentialMigration.migrate(from: source, to: store)
    }

    @discardableResult
    public static func confirmCredentialVerified(_ account: String) -> Bool {
        lock.lock()
        let store = backend
        let archive = plaintextArchive ?? (store as? FileSecretStore)
        lock.unlock()
        guard let file = archive else { return false }

        guard file.pendingVerification.contains(account) else { return false }
        let dropped = file.dropPlaintextAfterVerification(account)
        guard dropped, file.allAccounts().isEmpty, file.pendingVerification.isEmpty else { return dropped }

        if let fileBackend = store as? FileSecretStore, fileBackend === file { return dropped }
        return (try? file.removeStorageFile()) != nil
    }

    public static var pendingVerification: Set<String> {
        lock.lock()
        let store = backend
        let archive = plaintextArchive ?? (store as? FileSecretStore)
        lock.unlock()
        return archive?.pendingVerification ?? []
    }

    @discardableResult
    public static func consolidateIntoVault(accounts: [String]) -> VaultConsolidation.Report {
        lock.lock(); let store = backend; lock.unlock()
        guard let keychain = store as? KeychainSecretStore,
              keychain.entryLayout == .vault, !accounts.isEmpty else { return .init() }
        return VaultConsolidation.run(
            from: KeychainSecretStore(tier: .automatic, layout: .perAccount),
            to: keychain,
            accounts: accounts)
    }

    @discardableResult
    public static func migrateKeychainTier(accounts: [String]) -> KeychainTierMigration.Report {
        lock.lock(); let store = backend; lock.unlock()

        guard let keychain = store as? KeychainSecretStore, !accounts.isEmpty else { return .init() }

        guard keychain.dataProtectionIsWritable() else { return .init() }
        return KeychainTierMigration.migrate(
            from: KeychainSecretStore(tier: .classic),
            to: KeychainSecretStore(tier: .dataProtection),
            accounts: accounts)
    }

    public static func migratePlaintextTo(_ destination: SecretStore) -> CredentialMigration.Report {
        lock.lock()
        let store = backend
        let archive = plaintextArchive ?? (store as? FileSecretStore)
        lock.unlock()
        guard let source = archive else { return .init() }
        return CredentialMigration.migrate(from: source, to: destination)
    }

    private static func count(after store: SecretStore) -> Int {
        store.auditableAccounts()?.count ?? 0
    }

    private static func report(_ mutation: Mutation) {
        guard let onMutation else { return }
        onMutation(mutation)
    }
}

public enum CredentialStoreError: LocalizedError {
    case invalidAccount
    case writeFailed

    case storeUnreadable(CredentialStoreProblem)

    case keychainStatus(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .invalidAccount: return "凭据账号名不能为空"
        case .writeFailed: return "无法写入本机凭据存储"
        case let .storeUnreadable(problem):

            return problem.summary + "。为避免覆盖已保存的密码，这次没有写入。"
        case let .keychainStatus(status):
            return "系统钥匙串操作失败（状态码 \(status)）"
        }
    }
}
