import Foundation

public enum CredentialStoreProblem: Sendable, Equatable {
    case unreadable
    case undecodable
    case newerVersion(Int)
    case keychain(String)
    case notAuthorized

    public var summary: String {
        switch self {
        case .unreadable:
            return "本机凭据读不出来"
        case .undecodable:
            return "本机凭据已损坏，读不懂里面的内容"
        case let .newerVersion(version):
            return "本机凭据是更新版本的闪寻写入的（版本 \(version)）"
        case let .keychain(reason):
            return "系统钥匙串读不出来（\(reason)）"
        case .notAuthorized:
            return "没有获得钥匙串访问授权，密码可能还在里面"
        }
    }
}

public protocol SecretStore: Sendable {
    func save(_ value: String, account: String) throws
    func read(account: String) -> String?
    func read(account: String, allowInteraction: Bool) -> String?
    @discardableResult func delete(account: String) -> Bool
    func allAccounts() -> [String]
    var unreadableReason: CredentialStoreProblem? { get }

    func auditableAccounts() -> [String]?
    func existsForAudit(_ account: String) -> Bool?

    var isVaultPrimed: Bool { get }
    @discardableResult func primeVaultCache() -> Bool
}

public extension SecretStore {
    func read(account: String, allowInteraction: Bool) -> String? {
        read(account: account)
    }
    var isVaultPrimed: Bool { true }
    @discardableResult func primeVaultCache() -> Bool { true }
}

public final class InMemorySecretStore: SecretStore, Sendable {

    private let records = LockedBox<[String: String]>([:])

    public init() {}

    public func save(_ value: String, account: String) throws {
        guard !account.isEmpty else { throw CredentialStoreError.invalidAccount }
        records.update { $0[account] = value }
    }

    public func read(account: String) -> String? {
        nonEmpty(records.snapshot[account])
    }

    @discardableResult
    public func delete(account: String) -> Bool {
        records.update { $0.removeValue(forKey: account) }
        return true
    }

    public func allAccounts() -> [String] {
        Array(records.snapshot.keys).sorted()
    }

    public var unreadableReason: CredentialStoreProblem? { nil }

    public func auditableAccounts() -> [String]? { allAccounts() }

    public func existsForAudit(_ account: String) -> Bool? {
        records.snapshot[account] != nil
    }

    private func nonEmpty(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        return value
    }
}
