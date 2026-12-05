import Foundation

public enum CredentialMigration {

    public struct Failure: Sendable, Equatable {
        public let account: String
        public let reason: String
    }

    public struct Report: Sendable, Equatable {
        public var attempted: [String] = []
        public var added: [String] = []
        public var failures: [Failure] = []
        public var skippedAlreadyMigrated: [String] = []

        public var isEmpty: Bool { attempted.isEmpty }
    }

    public static func migrate(from source: FileSecretStore, to destination: SecretStore) -> Report {
        var report = Report()
        let pending = source.pendingVerification
        for account in source.allAccounts() {
            report.attempted.append(account)
            if pending.contains(account) {
                report.skippedAlreadyMigrated.append(account)
                continue
            }
            guard let value = source.plaintext(account) else {
                report.failures.append(Failure(account: account, reason: "明文读不出来"))
                continue
            }
            do {
                try destination.save(value, account: account)
                source.markMigrated(account)
                report.added.append(account)
            } catch {
                report.failures.append(Failure(account: account, reason: String(describing: error)))
            }
        }
        return report
    }

    public static func pendingVerification(in source: FileSecretStore) -> Set<String> {
        source.pendingVerification
    }
}
