import Foundation
import Security

public struct KeychainSecretStore: SecretStore {

    public enum LookupPolicy {

        public static func shouldTryTheOtherTier(after status: OSStatus) -> Bool {
            status == errSecItemNotFound || status == errSecMissingEntitlement
        }

        public static func meansAuthorizationWasRefused(_ status: OSStatus) -> Bool {
            status == errSecUserCanceled
                || status == errSecAuthFailed
                || status == errSecInteractionNotAllowed
                || status == errSecNoAccessForItem
        }
    }

    public enum Tier: Sendable {

        case automatic

        case dataProtection

        case classic
    }

    public enum Layout: Sendable {

        case vault

        case perAccount
    }

    private let service: String

    private let accessGroup: String?

    private let tier: Tier
    private let layout: Layout
    private let lastStatus = StatusBox()
    private let dataProtection = Box(true)

    private let vaultCache = VaultBox()

    private let vaultProblem = ProblemBox()

    public init(service: String = AppIdentity.currentKeychainService, accessGroup: String? = nil) {
        self.init(service: service, accessGroup: accessGroup, tier: .automatic, layout: .vault)
    }

    public init(service: String = AppIdentity.currentKeychainService,
                accessGroup: String? = nil, tier: Tier) {
        self.init(service: service, accessGroup: accessGroup, tier: tier, layout: .vault)
    }

    public init(service: String = AppIdentity.currentKeychainService,
                accessGroup: String? = nil, tier: Tier, layout: Layout) {
        self.service = service
        self.accessGroup = accessGroup
        self.tier = tier
        self.layout = layout
        switch tier {
        case .classic: dataProtection.value = false
        case .automatic, .dataProtection: break
        }
    }

    public var usesDataProtectionKeychain: Bool { dataProtection.value }

    public var entryLayout: Layout { layout }

    public var isVaultPrimed: Bool { layout != .vault || vaultCache.value != nil }

    @discardableResult
    public func primeVaultCache() -> Bool {
        guard layout == .vault else { return true }
        return decodedVault() != nil
    }

    public func save(_ value: String, account: String) throws {
        guard !account.isEmpty else { throw CredentialStoreError.invalidAccount }
        switch layout {
        case .perAccount: return try savePerAccount(value, account: account)
        case .vault: return try saveIntoVault(value, account: account)
        }
    }

    public func read(account: String) -> String? {
        guard !account.isEmpty else { return nil }
        switch layout {
        case .perAccount: return readPerAccount(account: account)
        case .vault: return readFromVault(account: account)
        }
    }

    public func read(account: String, allowInteraction: Bool) -> String? {
        guard !account.isEmpty else { return nil }
        if allowInteraction { return read(account: account) }
        guard let vault = vaultCache.value else {
            lastStatus.value = errSecInteractionNotAllowed
            return nil
        }
        let value = vault.value(for: account)
        lastStatus.value = value == nil ? errSecItemNotFound : errSecSuccess
        return value
    }

    @discardableResult
    public func delete(account: String) -> Bool {
        guard !account.isEmpty else { return false }
        switch layout {
        case .perAccount: return deletePerAccount(account: account)
        case .vault: return deleteFromVault(account: account)
        }
    }

    public func allAccounts() -> [String] {
        switch layout {
        case .perAccount: return allPerAccountAccounts()
        case .vault:
            guard let vault = decodedVault() else { return [] }
            return vault.accounts
        }
    }

    public var unreadableReason: CredentialStoreProblem? {

        if let problem = vaultProblem.value { return problem }
        guard let status = lastStatus.value, status != errSecSuccess else { return nil }

        if status == errSecItemNotFound { return nil }
        if LookupPolicy.meansAuthorizationWasRefused(status) { return .notAuthorized }
        return .keychain("状态码 \(status)")
    }

    public func auditableAccounts() -> [String]? { nil }

    public func existsForAudit(_ account: String) -> Bool? { nil }

    public func dataProtectionIsWritable() -> Bool {

        let probe = KeychainSecretStore(service: service + ".probe", accessGroup: accessGroup,
                                        tier: .dataProtection, layout: .vault)
        do {
            try probe.save("probe", account: Self.probeAccount)
        } catch {
            return false
        }
        return probe.delete(account: Self.probeAccount)
    }

    static let probeAccount = "__ff_probe__"

    private func decodedVault() -> CredentialVault? {
        if let cached = vaultCache.value { return cached }
        if vaultProblem.value != nil { return nil }
        var raw: String?
        let status: OSStatus = acrossTiers { protecting in
            var query = baseQuery(account: CredentialVault.itemAccount, dataProtection: protecting)
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var result: CFTypeRef?
            let code = SecItemCopyMatching(query as CFDictionary, &result)
            if let data = result as? Data { raw = String(data: data, encoding: .utf8) }
            return (code, data: nil as Bool?)
        }.status
        lastStatus.value = status

        guard status == errSecSuccess || status == errSecItemNotFound else { return nil }
        switch CredentialVault.decode(raw) {
        case .empty:

            let empty = CredentialVault()
            vaultCache.value = empty
            return empty
        case let .ok(vault):
            vaultCache.value = vault
            return vault
        case let .damaged(problem):

            vaultProblem.value = problem
            return nil
        }
    }

    private func readFromVault(account: String) -> String? {
        guard let vault = decodedVault() else { return nil }
        if vault.value(for: account) == nil, vault.isEmpty {

            lastStatus.value = errSecItemNotFound
        } else {
            lastStatus.value = errSecSuccess
        }
        return vault.value(for: account)
    }

    private func saveIntoVault(_ value: String, account: String) throws {
        guard var vault = decodedVault() else {
            if let problem = vaultProblem.value {
                throw CredentialStoreError.storeUnreadable(problem)
            }
            if let status = lastStatus.value, LookupPolicy.meansAuthorizationWasRefused(status) {
                throw CredentialStoreError.storeUnreadable(.notAuthorized)
            }
            throw CredentialStoreError.storeUnreadable(.undecodable)
        }
        vault.set(value, for: account)
        let status = writeVault(vault)
        lastStatus.value = status
        guard status == errSecSuccess else { throw CredentialStoreError.keychainStatus(status) }
        vaultCache.value = vault
    }

    private func deleteFromVault(account: String) -> Bool {
        guard var vault = decodedVault() else { return false }
        guard vault.value(for: account) != nil else {

            lastStatus.value = errSecItemNotFound
            return true
        }
        vault.remove(account)
        let status: OSStatus = vault.isEmpty ? removeVaultItem() : writeVault(vault)
        lastStatus.value = status
        let done = status == errSecSuccess || status == errSecItemNotFound
        if done { vaultCache.value = vault }
        return done
    }

    private func addOrUpdate(_ base: [String: Any], data: Data) -> OSStatus {
        var query = base
        query[kSecValueData as String] = data
        query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let added = SecItemAdd(query as CFDictionary, nil)
        guard added == errSecDuplicateItem else { return added }
        return SecItemUpdate(base as CFDictionary,
                             [kSecValueData as String: data] as CFDictionary)
    }

    private func writeVault(_ vault: CredentialVault) -> OSStatus {
        let data = Data(vault.encoded().utf8)
        return perform { protecting in
            addOrUpdate(baseQuery(account: CredentialVault.itemAccount, dataProtection: protecting),
                        data: data)
        }
    }

    private func removeVaultItem() -> OSStatus {
        switch tier {
        case .dataProtection, .classic:
            return perform { protecting in
                SecItemDelete(baseQuery(account: CredentialVault.itemAccount,
                                        dataProtection: protecting) as CFDictionary)
            }
        case .automatic:

            _ = SecItemDelete(baseQuery(account: CredentialVault.itemAccount,
                                        dataProtection: true) as CFDictionary)
            return perform { protecting in
                SecItemDelete(baseQuery(account: CredentialVault.itemAccount,
                                        dataProtection: protecting) as CFDictionary)
            }
        }
    }

    private func savePerAccount(_ value: String, account: String) throws {
        let data = Data(value.utf8)
        let status = perform { protecting in
            addOrUpdate(baseQuery(account: account, dataProtection: protecting), data: data)
        }
        lastStatus.value = status
        guard status == errSecSuccess else { throw CredentialStoreError.keychainStatus(status) }
    }

    private func readPerAccount(account: String) -> String? {

        let outcome: (status: OSStatus, data: Data?) = acrossTiers { protecting in
            var query = baseQuery(account: account, dataProtection: protecting)
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            return (status, result as? Data)
        }
        lastStatus.value = outcome.status
        guard outcome.status == errSecSuccess, let data = outcome.data,
              let value = String(data: data, encoding: .utf8), !value.isEmpty else { return nil }
        return value
    }

    private func deletePerAccount(account: String) -> Bool {
        switch tier {
        case .dataProtection, .classic:
            return finish(perform { protecting in
                SecItemDelete(baseQuery(account: account, dataProtection: protecting) as CFDictionary)
            })
        case .automatic:

            _ = SecItemDelete(baseQuery(account: account, dataProtection: true) as CFDictionary)
            return finish(SecItemDelete(baseQuery(account: account, dataProtection: false) as CFDictionary))
        }
    }

    private func allPerAccountAccounts() -> [String] {
        var result: CFTypeRef?
        let status = perform { protecting in
            var query = baseQuery(dataProtection: protecting)
            query[kSecReturnAttributes as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitAll
            return SecItemCopyMatching(query as CFDictionary, &result)
        }
        lastStatus.value = status
        guard status == errSecSuccess, let items = result as? [[String: Any]] else { return [] }
        return items.compactMap { $0[kSecAttrAccount as String] as? String }.sorted()
    }

    private func finish(_ status: OSStatus) -> Bool {
        lastStatus.value = status

        return status == errSecSuccess || status == errSecItemNotFound
    }

    func acrossTiers<T>(_ operation: (Bool) -> (status: OSStatus, data: T?)) -> (status: OSStatus, data: T?) {
        switch tier {
        case .dataProtection: return operation(true)
        case .classic: return operation(false)
        case .automatic: break
        }
        let first = dataProtection.value
        let result = operation(first)
        noteIfDataProtectionUnavailable(status: result.status, protecting: first)
        guard LookupPolicy.shouldTryTheOtherTier(after: result.status) else { return result }
        return operation(!first)
    }

    private func perform(_ operation: (Bool) -> OSStatus) -> OSStatus {
        switch tier {
        case .dataProtection: return operation(true)
        case .classic: return operation(false)
        case .automatic: break
        }
        let protecting = dataProtection.value
        let status = operation(protecting)
        guard status == errSecMissingEntitlement, protecting else { return status }
        dataProtection.value = false
        return operation(false)
    }

    private func noteIfDataProtectionUnavailable(status: OSStatus, protecting: Bool) {
        if protecting && status == errSecMissingEntitlement { dataProtection.value = false }
    }

    private func baseQuery(account: String? = nil, dataProtection protecting: Bool) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
        ]
        if protecting { query[kSecUseDataProtectionKeychain as String] = true }
        if let account { query[kSecAttrAccount as String] = account }
        if let accessGroup { query[kSecAttrAccessGroup as String] = accessGroup }
        return query
    }

    private final class StatusBox: Sendable {
        private let raw = LockedBox<OSStatus?>(nil)
        var value: OSStatus? {
            get { raw.snapshot }
            set { raw.snapshot = newValue }
        }
    }

    private final class Box: Sendable {
        private let raw: LockedBox<Bool>
        init(_ value: Bool) { raw = LockedBox(value) }
        var value: Bool {
            get { raw.snapshot }
            set { raw.snapshot = newValue }
        }
    }

    private final class VaultBox: Sendable {
        private let state = LockedBox<(vault: CredentialVault?, loaded: Bool)>((nil, false))
        var value: CredentialVault? {
            get { state.snapshot.loaded ? state.snapshot.vault : nil }
            set { state.snapshot = (newValue, newValue != nil) }
        }
    }

    private final class ProblemBox: Sendable {
        private let raw = LockedBox<CredentialStoreProblem?>(nil)
        var value: CredentialStoreProblem? {
            get { raw.snapshot }
            set { raw.snapshot = newValue }
        }
    }
}
