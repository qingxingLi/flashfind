import XCTest
@testable import FlashFindCore

final class CredentialLifecycleTests: XCTestCase {

    private var directory: URL!
    private var backend: InMemorySecretStore!

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("ff2-lifecycle-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        backend = InMemorySecretStore()
        CredentialStore.install(backend)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
        CredentialStore.install(InMemorySecretStore())
    }

    private func source(host: String = "nas-a.example", port: Int = 5000,
                        username: String = "alice") -> NASSourceConfig {
        NASSourceConfig(id: "固定的来源ID", host: host, port: port, username: username)
    }


    func testChangingHostDoesNotReuseTheOldCredential() throws {
        let original = source()
        try CredentialStore.save("s3cret", account: original.credentialAccount,
                                 identity: original.credentialIdentity)
        XCTAssertEqual(CredentialStore.read(account: original.credentialAccount,
                                            identity: original.credentialIdentity), "s3cret")

        let moved = source(host: "nas-b.example")
        XCTAssertNil(CredentialStore.read(account: moved.credentialAccount,
                                         identity: moved.credentialIdentity),
                     "换了目标地址还能读到旧密码 —— 那把密码属于原来那台设备，会被拿去连别人")
    }

    func testChangingPortDoesNotReuseTheOldCredential() throws {
        let original = source()
        try CredentialStore.save("s3cret", account: original.credentialAccount,
                                 identity: original.credentialIdentity)

        let moved = source(port: 5001)
        XCTAssertNil(CredentialStore.read(account: moved.credentialAccount,
                                         identity: moved.credentialIdentity),
                     "端口也是目标的一部分：同一台机换个端口可能就是另一套服务（5000/5001 常是不同的东西）")
    }

    func testChangingUsernameDoesNotReuseTheOldCredential() throws {
        let original = source()
        try CredentialStore.save("s3cret", account: original.credentialAccount,
                                 identity: original.credentialIdentity)

        let moved = source(username: "bob")
        XCTAssertNil(CredentialStore.read(account: moved.credentialAccount,
                                         identity: moved.credentialIdentity),
                     "换了账号还拿着前一个账号的密码去连，等于凭前人的身份进门")
    }

    func testIdentityFingerprintFollowsAllThreeFields() {
        XCTAssertNotEqual(source().credentialIdentity.fingerprint,
                          source(host: "nas-b.example").credentialIdentity.fingerprint)
        XCTAssertNotEqual(source().credentialIdentity.fingerprint,
                          source(port: 5001).credentialIdentity.fingerprint)
        XCTAssertNotEqual(source().credentialIdentity.fingerprint,
                          source(username: "bob").credentialIdentity.fingerprint)
        XCTAssertEqual(source().credentialIdentity,
                       source().credentialIdentity, "同样的三要素必须得到同样的身份")
    }

    func testIdentityIgnoresCaseAndSurroundingWhitespace() {
        XCTAssertEqual(source(host: "  NAS-A.example  ").credentialIdentity.fingerprint,
                       source(host: "nas-a.example").credentialIdentity.fingerprint)
    }

    func testIdentityFingerprintIsSHA256OverTheCanonicalForm() {
        XCTAssertEqual(source().credentialIdentity.fingerprint,
                       "fb929937d43bf22d47e596e8cf73b486a3f6f82001642537cd2ce60a91fbf1af")
        XCTAssertEqual(source(host: "nas-b.example").credentialIdentity.fingerprint,
                       "7e7c6bc10d190f9335d420d4d525fae6cc725ab6e801e2bcd4f33a44d2153675")
    }

    func testIdentityFingerprintIsA64CharacterLowercaseHexDigest() {
        let digest = source().credentialIdentity.fingerprint
        XCTAssertEqual(digest.count, 64)
        XCTAssertTrue(digest.allSatisfy { ($0 >= "0" && $0 <= "9") || ($0 >= "a" && $0 <= "f") },
                      "摘要必须是小写十六进制，实际是 \(digest)")
    }

    func testLegacyPlainValueNeverSatisfiesAnIdentity() throws {
        let account = source().credentialAccount
        try CredentialStore.save("老版本直接写的裸密码", account: account)
        XCTAssertNil(CredentialStore.read(account: account,
                                          identity: source().credentialIdentity),
                     "裸密文没有归属地，拿来就用等于把旧设备的密码送去新的目标")
    }



    func testTurningRememberPasswordOffDeletesTheCredential() throws {
        var remember = source()
        remember.rememberPassword = true
        try CredentialStore.save("s3cret", account: remember.credentialAccount,
                                 identity: remember.credentialIdentity)

        var forget = remember
        forget.rememberPassword = false
        XCTAssertTrue(CredentialStore.applyRememberPassword(false, config: forget),
                      "关掉「记住密码」必须真的删掉已存的那条")
        XCTAssertNil(CredentialStore.read(account: forget.credentialAccount),
                     "用户以为不保存了，实际密码还在 —— 这是从界面上完全看不出来的背离")
    }

    func testTurningRememberPasswordOnDeletesNothing() throws {
        let config = source()
        try CredentialStore.save("s3cret", account: config.credentialAccount,
                                 identity: config.credentialIdentity)
        XCTAssertFalse(CredentialStore.applyRememberPassword(true, config: config))
        XCTAssertEqual(CredentialStore.read(account: config.credentialAccount,
                                            identity: config.credentialIdentity), "s3cret")
    }

    func testRemovingASourceCleansUpEvenWhenItWasNotRemembered() throws {
        var forgotten = source()
        forgotten.rememberPassword = false
        try CredentialStore.save("s3cret", account: forgotten.credentialAccount,
                                 identity: forgotten.credentialIdentity)

        CredentialStore.removeSource(forgotten)
        XCTAssertNil(CredentialStore.read(account: forgotten.credentialAccount),
                     "删除来源必须无条件清凭据：flag 为 false 不代表后端里没有历史残留")
    }

    func testCoreDeleteHelpersStillCarryAReason() throws {
        let lines = try coreSource("CredentialStore.swift").split(separator: "\n").map(String.init)
        func body(of name: String) throws -> String {
            guard let start = lines.firstIndex(where: { $0.contains("func " + name + "(") }) else {
                XCTFail("找不到 \(name)"); return ""
            }
            var collected: [String] = []
            for line in lines[(start + 1)...] {
                if line.trimmingCharacters(in: .whitespaces) == "}" { break }
                collected.append(line)
            }
            return collected.joined(separator: "\n")
        }
        for name in ["applyRememberPassword", "removeSource"] {
            let code = try body(of: name)
            XCTAssertFalse(code.isEmpty, "没读到 \(name)，这条会假绿")
            XCTAssertTrue(code.contains("reason:"),
                          "Core 里的删除也要带原因：审计要能分清是谁动的（\(name)）")
        }
    }

    private func coreSource(_ name: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("Sources/FlashFindCore/" + name),
                          encoding: .utf8)
    }

    private func appLayerSource(_ name: String) throws -> String {
        if name == "AppModel.swift" { return try AppModelSource.readRaw(callerFilePath: #filePath) }
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("Sources/FlashFind2App/" + name),
                          encoding: .utf8)
    }

    private func coreBody(_ name: String, function: String) throws -> String {
        let lines = try coreSource(name).split(separator: "\n").map(String.init)
        guard let start = lines.firstIndex(where: { $0.contains("func " + function + "(") }) else {
            XCTFail("找不到 \(function)，这条会假绿"); return ""
        }
        var collected: [String] = []
        for line in lines[(start + 1)...] {
            if line.trimmingCharacters(in: .whitespaces) == "}" { break }
            collected.append(line)
        }
        return collected.joined(separator: "\n")
    }


    private struct RefusingStore: SecretStore {
        func save(_ value: String, account: String) throws { throw CredentialStoreError.writeFailed }
        func read(account: String) -> String? { nil }
        @discardableResult func delete(account: String) -> Bool { false }
        func allAccounts() -> [String] { [] }
        var unreadableReason: CredentialStoreProblem? { nil }
        func auditableAccounts() -> [String]? { [] }
        func existsForAudit(_ account: String) -> Bool? { false }
    }

    private func plaintextFile(withSecrets secrets: [String: String]) throws -> FileSecretStore {
        let store = FileSecretStore(directory: directory)
        for (account, secret) in secrets { try store.save(secret, account: account) }
        return store
    }

    func testMigrationFailureKeepsThePlaintext() throws {
        let account = source().credentialAccount
        let file = try plaintextFile(withSecrets: [account: "s3cret"])
        CredentialStore.install(RefusingStore(), plaintextSource: file)

        let report = CredentialStore.migrateLegacyPlaintext()
        XCTAssertFalse(report.failures.isEmpty, "目标后端写不进去，报告里必须有失败")
        XCTAssertTrue(report.added.isEmpty)
        XCTAssertEqual(file.plaintext(account), "s3cret",
                       "迁移失败的那一刻明文是**唯一副本** —— 删掉它就再也找不回来了")
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.fileURL.path))
    }

    func testVerifiedMigrationRemovesThePlaintext() throws {
        let account = source().credentialAccount
        let file = try plaintextFile(withSecrets: [account: "s3cret"])
        CredentialStore.install(backend, plaintextSource: file)

        let report = CredentialStore.migrateLegacyPlaintext()
        XCTAssertEqual(report.added, [account])
        XCTAssertEqual(backend.read(account: account), "s3cret")
        XCTAssertEqual(file.plaintext(account), "s3cret",
                       "写入成功就急着删明文，等于赌目标后端读得出来")
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.fileURL.path))

        XCTAssertTrue(CredentialStore.confirmCredentialVerified(account))
        XCTAssertNil(file.plaintext(account))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.fileURL.path),
                       "全部迁完之后不该留一个空的凭据文件：有没有明文密码不该靠读 JSON 才知道")
    }

    func testPlaintextSurvivesUntilItWasVerified() throws {
        let account = source().credentialAccount
        let file = try plaintextFile(withSecrets: [account: "s3cret"])
        CredentialStore.install(backend, plaintextSource: file)

        XCTAssertFalse(CredentialStore.confirmCredentialVerified(account),
                       "没写过就不能确认——否则密码会从两端同时消失")
        XCTAssertEqual(file.plaintext(account), "s3cret")
    }
}
