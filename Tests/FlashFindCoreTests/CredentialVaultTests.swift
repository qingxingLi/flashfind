import XCTest
@testable import FlashFindCore

final class CredentialVaultTests: XCTestCase {


    func testRoundTripKeepsEveryEntry() {
        var vault = CredentialVault()
        vault.set("p1", for: "nas-source:a")
        vault.set("p2", for: "nas-source:b")
        let decoded = CredentialVault.decode(vault.encoded())
        guard case let .ok(copy) = decoded else { return XCTFail("自己编码出来的东西读不回来：\(decoded)") }
        XCTAssertEqual(copy, vault)
        XCTAssertEqual(copy.value(for: "nas-source:a"), "p1")
        XCTAssertEqual(copy.value(for: "nas-source:b"), "p2")
    }

    func testEncodingIsStableRegardlessOfInsertionOrder() {
        var one = CredentialVault()
        one.set("p1", for: "nas-source:a")
        one.set("p2", for: "nas-source:b")
        var two = CredentialVault()
        two.set("p2", for: "nas-source:b")
        two.set("p1", for: "nas-source:a")
        XCTAssertEqual(one.encoded(), two.encoded())
        XCTAssertEqual(one.encoded(), one.encoded())
        XCTAssertEqual(one.encoded(),
                       "{\"v\":1,\"entries\":{\"nas-source:a\":\"p1\",\"nas-source:b\":\"p2\"}}",
                       "编码形态变了：键序、信封版本或分隔符动了")
    }

    func testMissingItemAndEmptyStringBothDecodeAsEmpty() {
        XCTAssertEqual(CredentialVault.decode(nil), .empty)
        XCTAssertEqual(CredentialVault.decode(""), .empty)
        XCTAssertEqual(CredentialVault.decode("   \n "), .empty)
    }

    func testDamagedPayloadIsRefusedRatherThanTreatedAsEmpty() {
        for payload in ["{", "不是 JSON", "[]", "{\"v\":1}", "{\"entries\":[]}", "{\"entries\":{\"a\":1}}"] {
            XCTAssertEqual(CredentialVault.decode(payload), .damaged(.undecodable),
                           "这个应当被判成损坏：\(payload)")
        }
    }

    func testNewerVersionIsRefused() {
        let payload = "{\"v\":\(CredentialVault.currentVersion + 1),\"entries\":{}}"
        XCTAssertEqual(CredentialVault.decode(payload), .damaged(.newerVersion(CredentialVault.currentVersion + 1)))
    }

    func testSpecialCharactersInAccountSurviveRoundTrip() {
        let account = "nas-source:他说\"走\" \\ 换行\n制表\t"
        var vault = CredentialVault()
        vault.set("secret", for: account)
        guard case let .ok(copy) = CredentialVault.decode(vault.encoded()) else {
            return XCTFail("含特殊字符的账号名把自己编码坏了")
        }
        XCTAssertEqual(copy.value(for: account), "secret")
    }

    func testEmptyValueIsNotAnEntry() {
        var vault = CredentialVault()
        vault.set("", for: "nas-source:a")
        XCTAssertNil(vault.value(for: "nas-source:a"), "空串等于没存：读出来是空串会让人以为密码是空的")
        XCTAssertTrue(vault.isEmpty)
    }

    func testRemovingTheLastEntryLeavesAnEmptyVault() {
        var vault = CredentialVault()
        vault.set("p", for: "a")
        vault.remove("a")
        XCTAssertTrue(vault.isEmpty)
        guard case let .ok(copy) = CredentialVault.decode(vault.encoded()) else {
            return XCTFail("空 vault 应该能读回来")
        }
        XCTAssertTrue(copy.isEmpty)
    }


    func testStoreDefaultsToTheConsolidatedLayout() throws {
        let source = try keychainStoreSource()
        XCTAssertEqual(source.components(separatedBy: "tier: .automatic, layout: .vault").count - 1, 1,
                       "两参 init 必须落到合并布局")
        XCTAssertEqual(source.components(separatedBy: "tier: tier, layout: .vault").count - 1, 1,
                       "钉住层级的 init 也必须落到合并布局")
        XCTAssertEqual(source.components(separatedBy: "layout: .perAccount").count - 1, 0,
                       "老布局不该在这里被实例化；它只作为迁移来源，由 CredentialStore 指名构造")
    }

    private var clientRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func keychainStoreSource() throws -> String {
        let url = clientRoot.appendingPathComponent("Sources/FlashFindCore/KeychainSecretStore.swift")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path),
                      "找不到 KeychainSecretStore.swift —— 路径换了的话这条测试会假绿，必须修")
        return try String(contentsOf: url, encoding: .utf8)
    }


    func testConsolidationMovesEveryStoredAccountAndDropsTheOldOnes() throws {
        let legacy = InMemorySecretStore()
        try legacy.save("p1", account: "nas-source:a")
        try legacy.save("p2", account: "nas-source:b")
        let vault = InMemorySecretStore()

        let report = VaultConsolidation.run(from: legacy, to: vault,
                                            accounts: ["nas-source:a", "nas-source:b", "nas-source:c"])

        XCTAssertEqual(report.moved, ["nas-source:a", "nas-source:b"])
        XCTAssertEqual(report.absent, ["nas-source:c"], "从没存过的要报「本来就没有」，不能算失败")
        XCTAssertTrue(report.failures.isEmpty)
        XCTAssertTrue(report.leftBehind.isEmpty)
        XCTAssertEqual(vault.read(account: "nas-source:a"), "p1")
        XCTAssertEqual(vault.read(account: "nas-source:b"), "p2")
        XCTAssertNil(legacy.read(account: "nas-source:a"), "搬完必须把老条目删掉，否则它还会继续要授权")
        XCTAssertNil(legacy.read(account: "nas-source:b"))
    }

    func testConsolidationKeepsTheOldEntryWhenTheNewOneCannotBeWritten() throws {
        let legacy = InMemorySecretStore()
        try legacy.save("p1", account: "nas-source:a")

        let report = VaultConsolidation.run(from: legacy, to: RefusingStore(),
                                            accounts: ["nas-source:a"])

        XCTAssertEqual(report.failures, ["nas-source:a"])
        XCTAssertTrue(report.moved.isEmpty)
        XCTAssertEqual(legacy.read(account: "nas-source:a"), "p1", "写失败还删了旧的：密码就此消失")
    }

    func testConsolidationDoesNotDropTheOldEntryWhenTheNewOneSilentlyVanishes() throws {
        let legacy = InMemorySecretStore()
        try legacy.save("p1", account: "nas-source:a")

        let report = VaultConsolidation.run(from: legacy, to: SilentlyDroppingStore(),
                                            accounts: ["nas-source:a"])

        XCTAssertEqual(report.failures, ["nas-source:a"], "写成功但读不回来，必须当成失败")
        XCTAssertTrue(report.moved.isEmpty)
        XCTAssertEqual(legacy.read(account: "nas-source:a"), "p1", "没确认新的一份就删了旧的：密码消失")
    }

    func testConsolidationIsIdempotent() throws {        let legacy = InMemorySecretStore()
        try legacy.save("p1", account: "nas-source:a")
        let vault = InMemorySecretStore()
        XCTAssertEqual(VaultConsolidation.run(from: legacy, to: vault, accounts: ["nas-source:a"]).moved.count, 1)

        let again = VaultConsolidation.run(from: legacy, to: vault, accounts: ["nas-source:a"])
        XCTAssertTrue(again.moved.isEmpty, "第二次不该再搬一遍")
        XCTAssertEqual(again.absent, ["nas-source:a"])
        XCTAssertEqual(vault.read(account: "nas-source:a"), "p1", "第二次跑不能把已经搬过去的那份弄丢")
    }

    func testConsolidationIgnoresDuplicateAccounts() throws {
        let legacy = InMemorySecretStore()
        try legacy.save("p1", account: "nas-source:a")
        let report = VaultConsolidation.run(from: legacy, to: InMemorySecretStore(),
                                            accounts: ["nas-source:a", "nas-source:a"])
        XCTAssertEqual(report.attempted, ["nas-source:a"])
        XCTAssertEqual(report.moved, ["nas-source:a"])
    }

    func testConsolidationDoesNothingForNonKeychainBackends() {
        CredentialStore.install(InMemorySecretStore())
        XCTAssertTrue(CredentialStore.consolidateIntoVault(accounts: ["nas-source:a"]).isEmpty)
        CredentialStore.install(InMemorySecretStore())
    }
}

private final class RefusingStore: SecretStore, @unchecked Sendable {
    func save(_ value: String, account: String) throws { throw CredentialStoreError.writeFailed }
    func read(account: String) -> String? { nil }
    func delete(account: String) -> Bool { false }
    func allAccounts() -> [String] { [] }
    var unreadableReason: CredentialStoreProblem? { .unreadable }
    func auditableAccounts() -> [String]? { nil }
    func existsForAudit(_ account: String) -> Bool? { nil }
}

private final class SilentlyDroppingStore: SecretStore, @unchecked Sendable {
    func save(_ value: String, account: String) throws {}
    func read(account: String) -> String? { nil }
    func delete(account: String) -> Bool { true }
    func allAccounts() -> [String] { [] }
    var unreadableReason: CredentialStoreProblem? { nil }
    func auditableAccounts() -> [String]? { nil }
    func existsForAudit(_ account: String) -> Bool? { nil }
}
