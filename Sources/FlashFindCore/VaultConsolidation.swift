import Foundation

public enum VaultConsolidation {

    public struct Report: Sendable, Equatable {
        public var attempted: [String] = []
        public var moved: [String] = []
        public var leftBehind: [String] = []
        public var absent: [String] = []
        public var failures: [String] = []

        public var isEmpty: Bool { attempted.isEmpty }
        public var changed: Bool { !moved.isEmpty || !leftBehind.isEmpty }
    }

    public static func run(from legacy: SecretStore, to vault: SecretStore,
                           accounts: [String]) -> Report {
        var report = Report()
        for account in accounts where !account.isEmpty {
            if report.attempted.contains(account) { continue }
            report.attempted.append(account)
            guard let value = legacy.read(account: account), !value.isEmpty else {
                report.absent.append(account)
                continue
            }
            do {
                try vault.save(value, account: account)
            } catch {
                report.failures.append(account)
                continue
            }
            guard vault.read(account: account) == value else {
                report.failures.append(account)
                continue
            }
            if legacy.delete(account: account) {
                report.moved.append(account)
            } else {
                report.leftBehind.append(account)
            }
        }
        return report
    }
}
