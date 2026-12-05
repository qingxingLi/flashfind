import XCTest
@testable import FlashFindCore

final class ReleaseBackendTests: XCTestCase {

    private let keychainBackend = "Keychain" + "SecretStore"
    private let fileBackend = "File" + "SecretStore"

    private var clientRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func contents(_ path: String) throws -> String {
        let url = clientRoot.appendingPathComponent(path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path),
                      "找不到 \(path) —— 路径换了的话这条测试会假绿，必须修")
        return try String(contentsOf: url, encoding: .utf8)
    }

    private func installSite() throws -> String {
        let text = try contents("Sources/FlashFind2App/FlashFind2App.swift")
        guard let start = text.range(of: "CredentialStore.install(") else {
            XCTFail("GUI 入口里没有凭据后端装配点 —— 那 App 跑在内存后端上，密码根本没存")
            return ""
        }
        return String(text[start.lowerBound...])
    }

    func testGUIAppInstallsTheKeychainBackend() throws {
        let site = try installSite()
        XCTAssertTrue(site.contains(keychainBackend),
                      "GUI App 的默认后端必须是系统钥匙串 —— 第一阶段的核心目标就是不再明文落盘")
    }

    func testGUIAppDoesNotFallBackToTheFileBackend() throws {
        let site = try installSite()
        let call = site.components(separatedBy: ")").first ?? site
        XCTAssertFalse(call.contains(fileBackend),
                       "文件后端又回到 GUI App 的默认装配上了：它还充任 Release 后端的话，第一阶段等于没做完")
    }

    func testGUIAppPassesThePlaintextSourceSoMigrationCanRead() throws {
        XCTAssertTrue(try installSite().contains("plaintextSource:"),
                      "迁移需要读旧 credentials.json，后端不是文件时只能靠 plaintextSource 这一个入口")
    }

    func testLegacyCredentialMigrationWaitsForInteractiveLogin() throws {
        let startup = try contents("Sources/FlashFind2App/FlashFind2App.swift")
        XCTAssertFalse(startup.contains("CredentialStore.migrateLegacyPlaintext()"))
        let body = try braceBalancedBlock(in: try contents("Sources/FlashFindCore/CredentialStore.swift"),
                                         anchor: "public static func read(account:")
        let gate = try XCTUnwrap(body.range(of: "allowInteraction, store is KeychainSecretStore"))
        let migration = try XCTUnwrap(body.range(of: "migrateLegacyPlaintext()"))
        XCTAssertLessThan(gate.lowerBound, migration.lowerBound)
        XCTAssertTrue(body.contains("store.unreadableReason == nil"), "拒绝授权后不能再走迁移重复弹框")
        XCTAssertTrue(body.contains("consolidateIntoVault(accounts: [account])"), "只迁移本次登录的旧钥匙串条目")
    }

    func testKeychainStoreFallsBackWhenTheEntitlementIsMissing() throws {
        let body = try braceBalancedBlock(in: try contents("Sources/FlashFindCore/KeychainSecretStore.swift"),
                                          anchor: "private func perform(")
        XCTAssertTrue(body.contains("errSecMissingEntitlement"),
                      "必须有 entitlement 缺失的兜底。实测：ad-hoc 试装包 SecItemAdd(DP) 直接 -34018")
        XCTAssertTrue(body.contains("dataProtection.value = false"),
                      "兜底要真的切换后端（记住这次降级），不能只是把失败吞掉")
    }

    func testFileBackendIsStillAvailableForMigrationAndTools() throws {
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: clientRoot.appendingPathComponent("Sources/FlashFindCore/FileSecretStore.swift").path),
            "文件后端是迁移源的落点，不能删")
    }

    func testSavesCarryTheIdentity() throws {
        let text = try contents("Sources/FlashFindCore/CredentialStore.swift")
        XCTAssertTrue(text.contains("CredentialEnvelope.wrap"),
                      "保存路径没封身份：写进去的凭据将来无法判断它属于哪个目标")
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
