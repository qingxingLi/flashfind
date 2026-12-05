import Foundation

public enum KeychainTierMigration {

    public struct Failure: Sendable, Equatable {
        public let account: String
        public let reason: String
    }

    public struct Report: Sendable, Equatable {
        public var attempted: [String] = []
        public var moved: [String] = []
        public var failures: [Failure] = []
        public var absentOnClassic: [String] = []
        public var abortedForMissingEntitlement = false

        public var isEmpty: Bool { attempted.isEmpty }
    }

    public static func migrate(from classic: SecretStore, to protection: SecretStore,
                               accounts: [String]) -> Report {
        var report = Report()
        for account in accounts where !account.isEmpty {
            report.attempted.append(account)
            guard let value = classic.read(account: account), !value.isEmpty else {
                report.absentOnClassic.append(account)
                continue
            }
            do {
                try protection.save(value, account: account)
            } catch let CredentialStoreError.keychainStatus(status)
                where status == errSecMissingEntitlement {
                report.abortedForMissingEntitlement = true
                return report
            } catch {
                report.failures.append(Failure(account: account, reason: String(describing: error)))
                continue
            }
            classic.delete(account: account)
            report.moved.append(account)
        }
        return report
    }
}
