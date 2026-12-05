import XCTest
import Security
@testable import FlashFindCore

final class KeychainLookupTests: XCTestCase {

    func testMissingItemAndMissingEntitlementBothJustifyAnotherLookup() {
        XCTAssertTrue(KeychainSecretStore.LookupPolicy.shouldTryTheOtherTier(after: errSecItemNotFound),
                      "经典钥匙串里的条目，在 DP 侧就是 -25300；不换层就等于「忘了密码」")
        XCTAssertTrue(KeychainSecretStore.LookupPolicy.shouldTryTheOtherTier(after: errSecMissingEntitlement),
                      "缺 entitlement 说明这层用不了，换一层是唯一的出路")
    }

    func testOtherStatusesDoNotTriggerAnotherLookup() {
        XCTAssertFalse(KeychainSecretStore.LookupPolicy.shouldTryTheOtherTier(after: errSecSuccess))
        XCTAssertFalse(KeychainSecretStore.LookupPolicy.shouldTryTheOtherTier(after: errSecAuthFailed))
        XCTAssertFalse(KeychainSecretStore.LookupPolicy.shouldTryTheOtherTier(after: errSecUserCanceled))
    }

    func testAutomaticTierReadsTheOtherTierAfterAMiss() {

        let store = KeychainSecretStore()
        var asked: [Bool] = []
        let result = store.acrossTiers { protecting in
            asked.append(protecting)
            return protecting
                ? (status: errSecItemNotFound, data: nil as String?)
                : (status: errSecSuccess, data: "s3cret")
        }
        XCTAssertEqual(asked, [true, false], "必须问过两层：先 DP，再经典")
        XCTAssertEqual(result.status, errSecSuccess)
        XCTAssertEqual(result.data, "s3cret", "密码在经典层，必须能读回来")
    }

    func testAutomaticTierStopsAtTheFirstHit() {
        let store = KeychainSecretStore()
        var asked: [Bool] = []
        let result = store.acrossTiers { protecting in
            asked.append(protecting)
            return (status: errSecSuccess, data: "dp-value")
        }
        XCTAssertEqual(asked, [true], "DP 侧有就不用再问经典层")
        XCTAssertEqual(result.data, "dp-value")
    }

    func testPinnedTiersNeverCrossOver() {
        var asked: [Bool] = []
        let result = KeychainSecretStore(tier: .classic).acrossTiers { protecting in
            asked.append(protecting)
            return (status: errSecItemNotFound, data: nil as String?)
        }
        XCTAssertEqual(asked, [false], "钉在经典层的实例只能问经典层")
        XCTAssertEqual(result.status, errSecItemNotFound)
    }

    func testBothTiersMissingReportsNotFound() {
        let store = KeychainSecretStore()
        let result = store.acrossTiers { _ in (status: errSecItemNotFound, data: nil as String?) }
        XCTAssertEqual(result.status, errSecItemNotFound)
        XCTAssertNil(result.data)
    }

    func testNoninteractiveReadNeverQueriesTheSystemKeychain() throws {
        let body = try braceBalancedBlock(in: try keychainStoreSource(),
                                          anchor: "public func read(account: String, allowInteraction: Bool)")
        XCTAssertTrue(body.contains("if allowInteraction { return read(account: account) }"))
        XCTAssertTrue(body.contains("vaultCache.value"))
        XCTAssertFalse(body.contains("decodedVault("))
        for call in ["SecItemCopyMatching(", "SecItemAdd(", "SecItemUpdate("] {
            XCTAssertFalse(body.contains(call), "启动和视图渲染只能使用内存缓存")
        }
        XCTAssertTrue(body.contains("errSecInteractionNotAllowed"), "未解锁不能被误报为密码不存在")
    }

    func testDeniedVaultReadCannotBecomeAnEmptyCachedVault() throws {
        let body = try braceBalancedBlock(in: try keychainStoreSource(), anchor: "private func decodedVault(")
        let statusGuard = try XCTUnwrap(body.range(of: "guard status == errSecSuccess || status == errSecItemNotFound else { return nil }"))
        let decode = try XCTUnwrap(body.range(of: "CredentialVault.decode(raw)"))
        XCTAssertLessThan(statusGuard.lowerBound, decode.lowerBound,
                          "取消/拒绝授权必须保留错误并允许重试，不能缓存成空表覆盖真实密码")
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

    private func coreSource(_ name: String) throws -> String {
        let url = clientRoot.appendingPathComponent("Sources/FlashFindCore/\(name)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path),
                      "找不到 \(name) —— 路径换了的话这条测试会假绿，必须修")
        return try String(contentsOf: url, encoding: .utf8)
    }

    func testTierMigrationProbesDataProtectionBeforeReadingTheClassicTier() throws {
        let body = try braceBalancedBlock(in: try coreSource("CredentialStore.swift"),
                                          anchor: "public static func migrateKeychainTier(accounts: [String])")
        XCTAssertTrue(body.contains("guard keychain.dataProtectionIsWritable() else { return .init() }"),
                      "升迁前没有探测 DP 可用性：会先白读一轮经典钥匙串，用户为此多点几次授权")
        let probe = try XCTUnwrap(body.range(of: "dataProtectionIsWritable()"))
        let migrate = try XCTUnwrap(body.range(of: "KeychainTierMigration.migrate"),
                                    "升迁调用不见了？先确认它是不是被改名了")
        XCTAssertLessThan(probe.lowerBound, migrate.lowerBound,
                          "探测必须排在读经典之前，否则探测就失去意义")
    }

    func testReadGoesThroughTheCrossTierLookup() throws {
        let source = try keychainStoreSource()
        for anchor in ["private func readPerAccount(account: String)",
                       "private func decodedVault("] {
            let body = try braceBalancedBlock(in: source, anchor: anchor)
            XCTAssertTrue(body.contains("acrossTiers"),
                          "\(anchor) 又变回单层查询了：密码存在经典钥匙串、进程又从 DP 起步时，会读成 nil")
            XCTAssertFalse(body.contains("perform("),
                           "\(anchor) 不能走 perform：它只在 -34018 时降级，而「找不到」是 -25300")
        }
    }

    func testDeleteCoversBothTiersInAutomaticMode() throws {
        let source = try keychainStoreSource()
        for anchor in ["private func removeVaultItem()",
                       "private func deletePerAccount(account: String)"] {
            let body = try braceBalancedBlock(in: source, anchor: anchor)

            let start = try XCTUnwrap(body.range(of: "case .automatic:"),
                                      "\(anchor) 里没有 switch 的 automatic 分支 —— 结构改了，这条断言要跟着改")
            let automaticBranch = String(body[start.upperBound...])
            let deletions = automaticBranch.components(separatedBy: "SecItemDelete").count - 1
            XCTAssertEqual(deletions, 2,
                           "\(anchor) 的自动档必须删两层（DP + 经典），实际出现 \(deletions) 次 SecItemDelete")
        }
    }

    private func braceBalancedBlock(in text: String, anchor: String) throws -> String {
        guard let hit = text.range(of: anchor) else { throw BlockNotFound(anchor: anchor) }
        guard let open = text[hit.upperBound...].firstIndex(of: "{") else {
            throw BlockNotFound(anchor: anchor)
        }
        var depth = 0
        var index = open
        while index < text.endIndex {
            let character = text[index]
            if character == "{" { depth += 1 }
            if character == "}" {
                depth -= 1
                if depth == 0 { return String(text[open...index]) }
            }
            index = text.index(after: index)
        }
        throw BlockNotFound(anchor: anchor)
    }

    private struct BlockNotFound: Error, CustomStringConvertible {
        let anchor: String
        var description: String { "找不到配平的块：\(anchor)" }
    }
}
