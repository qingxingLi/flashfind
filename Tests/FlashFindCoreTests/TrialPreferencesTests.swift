import XCTest
@testable import FlashFindCore

final class TrialPreferencesTests: XCTestCase {

    func testNASSourcesStorageKeyStaysCompatibleWithSavedConfigs() {
        XCTAssertEqual(NASSourcePersistence.storageKey, "ff2.nasSources.v1")
        XCTAssertTrue(NASSourcePersistence.storageKey.hasPrefix(NASSourcePersistence.prefix))
    }

    func testTrialNASSourcesSurviveRelaunchWhileOtherPreferencesStayInMemory() throws {
        let suite = "com.flashfind.tests.trial-preferences.\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }

        let source = NASSourceConfig(id: "trial-test-nas", name: "验收 NAS",
                                     vendor: .synology, host: "192.0.2.10", port: 5001,
                                     username: "tester", scopes: ["home"], rememberPassword: true)
        let encoded = try JSONEncoder().encode([source])

        let first = TrialPreferences.make(
            memoryValues: ["ff2.localEnabled": true],
            suiteName: suite)
        first.set(encoded, forKey: NASSourcePersistence.storageKey)
        UserDefaults(suiteName: suite)?.synchronize()

        let relaunched = TrialPreferences.make(suiteName: suite)
        let reloaded = try XCTUnwrap(relaunched.data(forKey: NASSourcePersistence.storageKey))
        XCTAssertEqual(try JSONDecoder().decode([NASSourceConfig].self, from: reloaded), [source],
                       "试用包退出重开后必须还能读到主机/账号/记住密码标记")
        XCTAssertNil(relaunched.object(forKey: "ff2.localEnabled"),
                     "除引导和 NAS 来源外的试用偏好仍应留在内存，不写盘")
    }

    func testTrialPreferencesStillKeepOnboardingCompletion() {
        let suite = "com.flashfind.tests.trial-preferences.\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }

        let store = OnboardingStore(preferences: TrialPreferences.make(suiteName: suite))
        store.markCompleted()
        UserDefaults(suiteName: suite)?.synchronize()

        let relaunched = OnboardingStore(preferences: TrialPreferences.make(suiteName: suite))
        XCTAssertTrue(relaunched.completed, "加 NAS 来源时不能把引导完成状态挤出持久前缀")
    }

    func testTrialNASSourcesAndVaultCredentialsSurviveRelaunchEndToEnd() throws {
        let suite = "com.flashfind.tests.trial-preferences.\(UUID().uuidString)"
        let tempDir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("ff2-trial-cred-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: tempDir)
            CredentialStore.install(InMemorySecretStore())
        }

        // 第一次启动：保存测试 NAS 来源到试用包独立 suite，并将密码封包写入独立 vault
        let source = NASSourceConfig(id: "trial-e2e-nas", name: "测试 NAS",
                                     vendor: .synology, host: "192.0.2.10", port: 5001,
                                     username: "tester", scopes: ["/Documents"], rememberPassword: true)
        let firstPrefs = TrialPreferences.make(memoryValues: ["ff2.localEnabled": true], suiteName: suite)
        firstPrefs.set(try JSONEncoder().encode([source]), forKey: NASSourcePersistence.storageKey)
        UserDefaults(suiteName: suite)?.synchronize()

        var vault = CredentialVault()
        let wrapped = CredentialEnvelope.wrap("test-pass-only", identity: source.credentialIdentity)
        vault.set(wrapped, for: source.credentialAccount)
        let vaultFile = tempDir.appendingPathComponent("trial-vault.json")
        try Data(vault.encoded().utf8).write(to: vaultFile)

        // 模拟退出重开：新建 TrialPreferences（内存清空），从持久 suite 读回 NAS 来源并解封 vault
        let relaunchedPrefs = TrialPreferences.make(suiteName: suite)
        let reloadedData = try XCTUnwrap(relaunchedPrefs.data(forKey: NASSourcePersistence.storageKey))
        let reloadedSources = try JSONDecoder().decode([NASSourceConfig].self, from: reloadedData)
        XCTAssertEqual(reloadedSources, [source])

        let decoded = CredentialVault.decode(try String(contentsOf: vaultFile, encoding: .utf8))
        guard case let .ok(reloadedVault) = decoded else {
            return XCTFail("模拟重开后 vault 解码失败：\(decoded)")
        }
        let reloadedSource = try XCTUnwrap(reloadedSources.first)
        let rawEnvelope = try XCTUnwrap(reloadedVault.value(for: reloadedSource.credentialAccount))
        XCTAssertEqual(CredentialEnvelope.unwrap(rawEnvelope, identity: reloadedSource.credentialIdentity),
                       "test-pass-only", "重开后用持久化恢复的 NAS 来源身份必须能解封出对应密码")
        XCTAssertNil(relaunchedPrefs.object(forKey: "ff2.localEnabled"),
                     "非引导/非 NAS 偏好退出后仍应清空")
    }

    func testTrialAppWiresPersistentNASSourcesAndIsolatedCredentialAccess() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let app = try String(contentsOf: root.appendingPathComponent("Sources/FlashFind2App/FlashFind2App.swift"),
                             encoding: .utf8)
        XCTAssertTrue(app.contains("TrialPreferences.make("),
                      "试用包必须通过 TrialPreferences 持久化引导状态与 NAS 来源")
        XCTAssertTrue(app.contains("credentialAccessAllowed: isTrialBundle"),
                      "试用包必须允许启动时解锁自己的钥匙串 vault，同时保持非 trial 验收包禁止访问钥匙串")
        XCTAssertTrue(app.contains("AppIdentity.isTrial ? nil : FileSecretStore()"),
                      "试用包不能挂载正式版的旧明文 credentials.json 迁移源，避免跨版本污染")
    }

    func testTrialPersistenceSuiteAndKeychainServiceAreIsolatedFromProduction() {
        let trialSuite = AppIdentity.trialBundleID + ".onboarding"
        let trialService = AppIdentity.keychainService(from: AppIdentity.trialBundleID)
        let prodService = AppIdentity.keychainService(from: AppIdentity.productionBundleID)
        XCTAssertNotEqual(trialSuite, AppIdentity.productionBundleID)
        XCTAssertEqual(trialService, "com.flashfind.v2.trial.credentials")
        XCTAssertEqual(prodService, "com.flashfind.v2.credentials")
        XCTAssertNotEqual(trialService, prodService)
    }
}
