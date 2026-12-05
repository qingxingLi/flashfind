import XCTest
@testable import FlashFindCore

final class KeychainTierMigrationTests: XCTestCase {

    private func classic(_ secrets: [String: String]) -> InMemorySecretStore {
        let store = InMemorySecretStore()
        for (account, secret) in secrets { try? store.save(secret, account: account) }
        return store
    }

    func testKeychainStoreCanBePinnedToATier() {
        XCTAssertFalse(KeychainSecretStore(tier: .classic).usesDataProtectionKeychain,
                       "钉在经典层的实例不该自称走 DP")
        XCTAssertTrue(KeychainSecretStore(tier: .dataProtection).usesDataProtectionKeychain,
                      "钉在 DP 层的实例不许自动降级：失败要如实报出来，否则永远看不出 entitlement 到位")
    }

    func testTierMigrationMovesTheValueAndDropsTheClassicCopy() {
        let source = classic(["nas-source:a": "s3cret"])
        let target = InMemorySecretStore()

        let report = KeychainTierMigration.migrate(from: source, to: target,
                                                   accounts: ["nas-source:a"])
        XCTAssertEqual(report.moved, ["nas-source:a"])
        XCTAssertEqual(target.read(account: "nas-source:a"), "s3cret")
        XCTAssertNil(source.read(account: "nas-source:a"),
                     "搬走之后经典侧那一份必须消失：留着就是两份密码，删来源只删得掉一份")
    }

    func testTierMigrationKeepsTheClassicCopyWhenTheDPCopyFailed() {
        let source = classic(["nas-source:a": "s3cret"])
        let refusing = RefusingStore(status: errSecIO)

        let report = KeychainTierMigration.migrate(from: source, to: refusing,
                                                   accounts: ["nas-source:a"])
        XCTAssertEqual(report.moved, [])
        XCTAssertEqual(report.failures.count, 1)
        XCTAssertEqual(source.read(account: "nas-source:a"), "s3cret",
                       "DP 侧没写进去就把经典侧删了 —— 密码两头落空，用户只能一台一台重输")
    }

    func testTierMigrationSkipsAccountsThatAreNotOnClassic() {
        let source = classic([:])
        let target = InMemorySecretStore()
        let report = KeychainTierMigration.migrate(from: source, to: target,
                                                   accounts: ["nas-source:a"])
        XCTAssertEqual(report.absentOnClassic, ["nas-source:a"])
        XCTAssertEqual(report.moved, [])
        XCTAssertTrue(report.failures.isEmpty,
                      "没存过不是失败：每次启动都报一批失败会把真故障淹没掉")
    }

    func testTierMigrationAbortsWhenTheEntitlementIsMissing() {
        let source = classic(["nas-source:a": "s3cret", "nas-source:b": "s3cret"])
        let refusing = RefusingStore(status: errSecMissingEntitlement)

        let report = KeychainTierMigration.migrate(from: source, to: refusing,
                                                   accounts: ["nas-source:a", "nas-source:b"])
        XCTAssertTrue(report.abortedForMissingEntitlement)
        XCTAssertEqual(report.attempted, ["nas-source:a"], "第一条就中止，不该把剩下的再试一遍")
        XCTAssertEqual(source.read(account: "nas-source:a"), "s3cret")
        XCTAssertEqual(source.read(account: "nas-source:b"), "s3cret")
    }

    func testTierMigrationIsASkipWhenTheBackendIsNotKeychain() {
        CredentialStore.install(InMemorySecretStore())
        let report = CredentialStore.migrateKeychainTier(accounts: ["nas-source:a"])
        XCTAssertTrue(report.isEmpty, "非钥匙串后端没有「层级」这回事，应当整体跳过")
    }

    func testTierMigrationWaitsForExplicitLogin() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let startup = try String(contentsOf: root.appendingPathComponent("Sources/FlashFind2App/FlashFind2App.swift"),
                                 encoding: .utf8)
        let store = try String(contentsOf: root.appendingPathComponent("Sources/FlashFindCore/CredentialStore.swift"),
                               encoding: .utf8)
        XCTAssertFalse(startup.contains("CredentialStore.migrateKeychainTier(accounts:"))
        XCTAssertTrue(store.contains("migrateKeychainTier(accounts: [account])"))
        XCTAssertFalse(startup.contains("allAccounts()"), "启动路径不能枚举钥匙串")
    }

    private struct RefusingStore: SecretStore {
        let status: OSStatus
        init(status: OSStatus) { self.status = status }
        func save(_ value: String, account: String) throws {
            throw CredentialStoreError.keychainStatus(status)
        }
        func read(account: String) -> String? { nil }
        @discardableResult func delete(account: String) -> Bool { false }
        func allAccounts() -> [String] { [] }
        var unreadableReason: CredentialStoreProblem? { nil }
        func auditableAccounts() -> [String]? { [] }
        func existsForAudit(_ account: String) -> Bool? { false }
    }
}
