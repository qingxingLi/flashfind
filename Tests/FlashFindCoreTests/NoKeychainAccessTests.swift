import XCTest
@testable import FlashFindCore

final class NoKeychainAccessTests: XCTestCase {

    private static let forbidden = [
        "SecItemCopyMatching", "SecItemAdd", "SecItemUpdate", "SecItemDelete",
        "SecKeychainFindGenericPassword", "SecKeychainAddGenericPassword",
        "SecKeychainSetUserInteractionAllowed",
    ]

    private static let allowedFile = "KeychainSecretStore.swift"

    private var sourcesRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources", isDirectory: true)
    }

    private var testsRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    }

    private func codeLines(in text: String) -> [(number: Int, text: String)] {
        var result: [(Int, String)] = []
        for (offset, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("//") || trimmed.hasPrefix("*") || trimmed.hasPrefix("/*") { continue }
            result.append((offset + 1, String(line)))
        }
        return result
    }

    private func swiftFiles(under root: URL) -> [URL] {
        var files: [URL] = []
        let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles])
        while let url = enumerator?.nextObject() as? URL {
            if url.pathExtension == "swift" { files.append(url) }
        }
        return files
    }

    private func source(named name: String) throws -> String {
        let url = swiftFiles(under: sourcesRoot).first { $0.lastPathComponent == name }
        return try String(contentsOf: try XCTUnwrap(url), encoding: .utf8)
    }


    func testTheWhitelistedFileStillExists() {
        let names = swiftFiles(under: sourcesRoot).map(\.lastPathComponent)
        XCTAssertTrue(names.contains(Self.allowedFile),
                      "\(Self.allowedFile) 不见了。它若被改名，上面的扫描会悄悄跳过它而变成假绿")
    }

    func testProductCodeNeverTouchesKeychainItemsOutsideTheStore() throws {
        let files = swiftFiles(under: sourcesRoot)
        XCTAssertFalse(files.isEmpty, "没扫到任何 .swift —— 路径算错了，这条测试会假绿，必须查")

        var offenses: [String] = []
        for file in files where file.lastPathComponent != Self.allowedFile {
            let text = try String(contentsOf: file, encoding: .utf8)
            for line in codeLines(in: text) {
                for api in Self.forbidden where line.text.contains(api) {
                    offenses.append("\(file.lastPathComponent):\(line.number) \(api)")
                }
            }
        }

        XCTAssertEqual(
            offenses, [],
            """
            除 \(Self.allowedFile) 之外又有代码去碰钥匙串了。
            每碰一次，用户就可能多一个授权弹窗（ad-hoc 包每次构建 cdhash 都变，条目 ACL 必然不认）。
            钥匙串访问一律收进 \(Self.allowedFile)。违例：
            \(offenses.joined(separator: "\n"))
            """)
    }

    func testCredentialStoreDoesNotImportSecurity() throws {
        let imports = codeLines(in: try source(named: "CredentialStore.swift"))
            .map(\.text)
            .filter { $0.trimmingCharacters(in: .whitespaces).hasPrefix("import ") }
        XCTAssertFalse(imports.contains("import Security"),
                       "CredentialStore 又 import Security 了 —— 钥匙串只该由 \(Self.allowedFile) 碰。")
    }


    func testSecretStoresDoNotWriteToUserDefaults() throws {
        for name in ["CredentialStore.swift", "SecretStore.swift",
                     "FileSecretStore.swift", Self.allowedFile] {
            let code = codeLines(in: try source(named: name)).map(\.text).joined(separator: "\n")
            XCTAssertFalse(code.contains("UserDefaults"),
                           "\(name) 不许把凭据写进 UserDefaults —— 它没有权限保护")
        }
    }

    private static let allowedInstantiations: [String: String] = [
        "KeychainTierMigrationTests.swift":
            "只读取 `usesDataProtectionKeychain` 状态位来证明「钉住层级」生效；"
            + "全程不调用 save/read/delete，因此不会触发任何钥匙串访问",
        "KeychainLookupTests.swift":
            "只构造后调用 `acrossTiers`，查询动作由假闭包注入（永不进入 Security 框架）；"
            + "全程不调用 save/read/delete，因此不会触发任何钥匙串访问"
    ]

    func testTestsNeverInstantiateTheRealKeychainStore() throws {
        var offenders: [String] = []
        let myself = URL(fileURLWithPath: #filePath).lastPathComponent
        for file in swiftFiles(under: testsRoot) where file.lastPathComponent != myself {
            let text = try String(contentsOf: file, encoding: .utf8)
            let name = file.lastPathComponent
            for line in codeLines(in: text) where line.text.contains("KeychainSecretStore(") {
                guard Self.allowedInstantiations[name] != nil else {
                    offenders.append("\(name):\(line.number)")
                    continue
                }
                for io in [".save(", ".read(", ".delete(", "allAccounts("] where line.text.contains(io) {
                    offenders.append("\(name):\(line.number) 白名单内却发起了钥匙串 IO（\(io)）")
                }
            }
        }
        XCTAssertEqual(offenders, [],
                       "测试里出现了真实钥匙串后端。要测迁移就传 InMemorySecretStore 当目标：\(offenders)")
    }

    func testInstantiationWhitelistCarriesAReason() {
        for (name, reason) in Self.allowedInstantiations {
            XCTAssertGreaterThan(reason.count, 10,
                                 "白名单里的 \(name) 必须写明为什么它可以构造真实后端")
        }
    }


    func testCredentialBackendIsInstalledBeforeTheModelIsBuilt() throws {
        let root = sourcesRoot.appendingPathComponent("FlashFind2App", isDirectory: true)
        let url = swiftFiles(under: root).first { $0.lastPathComponent == "FlashFind2App.swift" }
        let text = try String(contentsOf: try XCTUnwrap(url), encoding: .utf8)

        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        func line(of needle: String) -> Int? { lines.firstIndex { $0.contains(needle) } }

        let install = try XCTUnwrap(line(of: "credentialBackendInstalled"),
                                    "找不到凭据后端装配点 —— 没装的话整个 App 跑在内存后端上")
        let model = try XCTUnwrap(line(of: "let model: AppModel"),
                                  "找不到 model 声明，无法判断装配顺序")
        XCTAssertLessThan(install, model,
                          "凭据后端必须在 model 之前装配，否则 AppModel 初始化时读不到已保存的凭据")
    }
}
