import XCTest
@testable import FlashFindCore

final class CredentialStoreTests: XCTestCase {

    private var directory: URL!

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("ff2-credential-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        CredentialStore.useDirectory(directory)
    }

    override func tearDownWithError() throws {
        CredentialStore.useDirectory(nil)
        try? FileManager.default.removeItem(at: directory)
    }

    private let account = "nas-source:0000BBBB-1111-4222-8333-000000000002"

    func testSavedCredentialCanBeReadBack() throws {
        try CredentialStore.save("s3cret", account: account)
        XCTAssertEqual(CredentialStore.read(account: account), "s3cret")
    }

    func testMissingCredentialReadsAsNil() {
        XCTAssertNil(CredentialStore.read(account: "nas-source:不存在"))
    }

    func testEmptyValueReadsAsNil() throws {

        try CredentialStore.save("", account: account)
        XCTAssertNil(CredentialStore.read(account: account))
    }

    func testSaveOverwritesPreviousValue() throws {
        try CredentialStore.save("old", account: account)
        try CredentialStore.save("new", account: account)
        XCTAssertEqual(CredentialStore.read(account: account), "new")
    }

    func testDeleteRemovesCredentialAndIsIdempotent() throws {
        try CredentialStore.save("s3cret", account: account)
        XCTAssertTrue(CredentialStore.delete(account: account))
        XCTAssertNil(CredentialStore.read(account: account))

        XCTAssertTrue(CredentialStore.delete(account: account))
    }

    func testCredentialsSurviveProcessRestart() throws {
        try CredentialStore.save("s3cret", account: account)

        CredentialStore.useDirectory(directory)
        XCTAssertEqual(CredentialStore.read(account: account), "s3cret")
    }

    func testDefaultLocationIsUnderApplicationSupport() throws {
        CredentialStore.useDirectory(nil)
        defer { CredentialStore.useDirectory(directory) }
        let path = CredentialStore.fileURL.path
        XCTAssertTrue(path.hasSuffix("Library/Application Support/FlashFind2/credentials.json"),
                      "默认落点必须是 Application Support/FlashFind2，实际：\(path)")
        XCTAssertTrue(path.hasPrefix(NSHomeDirectory()), "必须落在本用户 home 下，实际：\(path)")
    }

    func testEmptyAccountIsRejected() {
        XCTAssertThrowsError(try CredentialStore.save("s3cret", account: ""))
    }

    func testInteractiveReadReportsSoTheWindowCanBeBroughtBack() throws {
        var reports = 0
        CredentialStore.onInteractiveRead = { reports += 1 }
        defer { CredentialStore.onInteractiveRead = nil }

        try CredentialStore.save("s3cret", account: account)
        XCTAssertEqual(CredentialStore.read(account: account), "s3cret")
        XCTAssertEqual(reports, 0, "后台读不会弹授权框，不能报")

        XCTAssertEqual(CredentialStore.read(account: account, allowInteraction: true), "s3cret")
        XCTAssertEqual(reports, 1, "用户点的登录会弹授权框，读完必须报一声")
    }

    func testInteractiveReadReportsEvenWhenNothingComesBack() {
        var reports = 0
        CredentialStore.onInteractiveRead = { reports += 1 }
        defer { CredentialStore.onInteractiveRead = nil }

        XCTAssertNil(CredentialStore.read(account: "nas-source:从没存过", allowInteraction: true))
        XCTAssertEqual(reports, 1, "读不到也不能把这一声吞掉")
    }

    func testFileIsOwnerReadWriteOnlyAndDirectoryIsOwnerOnly() throws {
        try CredentialStore.save("s3cret", account: account)
        let filePermissions = try permissions(of: CredentialStore.fileURL)
        XCTAssertEqual(filePermissions, 0o600, "凭据文件必须只有本人可读写")
        let directoryPermissions = try permissions(of: directory)
        XCTAssertEqual(directoryPermissions, 0o700, "凭据目录必须只有本人可进入")
    }

    func testNoTemporaryFileIsLeftBehind() throws {
        try CredentialStore.save("s3cret", account: account)
        try CredentialStore.save("s3cret2", account: account)
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            .filter { $0.hasSuffix(".tmp") }
        XCTAssertTrue(leftovers.isEmpty, "写入用的临时文件必须被改名或清掉，实际残留：\(leftovers)")
    }

    func testSecureStorageFacadeStillUsesTheSameStore() throws {

        try SecureStorage.save("viaFacade", account: account)
        XCTAssertEqual(SecureStorage.read(account: account), "viaFacade")
        XCTAssertEqual(CredentialStore.read(account: account), "viaFacade")
        XCTAssertTrue(SecureStorage.delete(account: account))
        XCTAssertNil(CredentialStore.read(account: account))
    }

    func testFileReadsDoNotRequireInteraction() throws {
        try CredentialStore.save("s3cret", account: account)
        XCTAssertEqual(CredentialStore.read(account: account, allowInteraction: false), "s3cret")
        XCTAssertEqual(CredentialStore.read(account: account, allowInteraction: true), "s3cret")
    }

    func testSilentReadDefersAuthorizationUntilExplicitLoginAndCanRetry() {
        let store = InteractionStore()
        CredentialStore.install(store)
        XCTAssertNil(CredentialStore.read(account: account))
        XCTAssertEqual(CredentialStore.currentProblem, .notAuthorized)
        XCTAssertEqual(store.policies, [false], "启动不能变成交互式读取")
        XCTAssertEqual(CredentialStore.read(account: account, allowInteraction: true), "fixture-secret")
        XCTAssertEqual(SecureStorage.read(account: account), "fixture-secret")
        XCTAssertEqual(store.policies, [false, true, false], "授权后静默读取可复用进程内凭据")
    }

    func testCancelledAuthorizationCanBeRetriedWithoutLosingTheSavedCredential() {
        let store = InteractionStore()
        store.denyNextInteraction = true
        CredentialStore.install(store)
        XCTAssertNil(CredentialStore.read(account: account, allowInteraction: true))
        XCTAssertEqual(CredentialStore.currentProblem, .notAuthorized)
        XCTAssertNil(CredentialStore.read(account: account))
        XCTAssertEqual(CredentialStore.read(account: account, allowInteraction: true), "fixture-secret")
        XCTAssertEqual(store.policies, [true, false, true])
    }

    private final class InteractionStore: SecretStore, @unchecked Sendable {
        var policies: [Bool] = []
        var unlocked = false
        var denyNextInteraction = false
        func read(account: String) -> String? { read(account: account, allowInteraction: true) }
        func read(account: String, allowInteraction: Bool) -> String? {
            policies.append(allowInteraction)
            if allowInteraction, denyNextInteraction {
                denyNextInteraction = false
                return nil
            }
            if allowInteraction { unlocked = true }
            return unlocked ? "fixture-secret" : nil
        }
        func save(_ value: String, account: String) throws {}
        func delete(account: String) -> Bool { true }
        func allAccounts() -> [String] { [] }
        var unreadableReason: CredentialStoreProblem? { unlocked ? nil : .notAuthorized }
        func auditableAccounts() -> [String]? { nil }
        func existsForAudit(_ account: String) -> Bool? { nil }
    }

    func testInjectedDirectoryDoesNotTouchTheRealLocation() throws {

        try CredentialStore.save("s3cret", account: account)
        let real = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/FlashFind2/credentials.json")
        XCTAssertNotEqual(CredentialStore.fileURL.path, real.path)
    }

    private func permissions(of url: URL) throws -> Int {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes[.posixPermissions] as? NSNumber)?.intValue ?? -1
    }
}

final class CredentialMutationAuditTests: XCTestCase {

    private var directory: URL!
    private var observed: [CredentialStore.Mutation] = []

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("ff2-audit-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        CredentialStore.useDirectory(directory)
        observed = []
        CredentialStore.onMutation = { [weak self] mutation in self?.observed.append(mutation) }
    }

    override func tearDownWithError() throws {
        CredentialStore.onMutation = nil
        CredentialStore.useDirectory(nil)
        try? FileManager.default.removeItem(at: directory)
    }

    private let account = "nas-source:0000AAAA-1111-4222-8333-000000000001"

    func testSaveIsReportedWithoutLeakingThePassword() throws {
        try CredentialStore.save("s3cret", account: account, reason: "连接成功后保存（向导）")
        XCTAssertEqual(observed.count, 1)
        let mutation = try XCTUnwrap(observed.first)
        XCTAssertEqual(mutation.operation, .save)
        XCTAssertEqual(mutation.storedCount, 1)
        XCTAssertEqual(mutation.reason, "连接成功后保存（向导）")

        XCTAssertEqual(mutation.sourceKey, "0000AAAA-1111-4222-8333-000000000001")
        XCTAssertFalse(mutation.sourceKey.contains("nas-source:"), "账号名前缀要脱敏掉")
        XCTAssertFalse(String(describing: mutation).contains("s3cret"), "审计记录里不许出现密码")
    }

    func testDeletingTheLastRecordIsReportedAsAnEmptyStore() throws {
        try CredentialStore.save("s3cret", account: account, reason: "连接成功后保存（向导）")
        observed = []
        CredentialStore.delete(account: account, reason: "地址或账号已改动，旧密码不再适用")
        let mutation = try XCTUnwrap(observed.first)
        XCTAssertEqual(mutation.operation, .delete)
        XCTAssertEqual(mutation.storedCount, 0, "删掉最后一条之后剩余条数必须是 0")
        XCTAssertEqual(mutation.reason, "地址或账号已改动，旧密码不再适用")

        let data = try Data(contentsOf: CredentialStore.fileURL)
        let document = try JSONDecoder().decode(DocumentStub.self, from: data)
        XCTAssertTrue(document.records.isEmpty, "删掉最后一条之后文件里应当一条都不剩")
    }

    private struct DocumentStub: Decodable {
        var version: Int
        var records: [String: String]
    }

    func testDeletingAMissingRecordIsNotReported() {
        XCTAssertTrue(CredentialStore.delete(account: "nas-source:不存在", reason: "来源已被用户移除"))
        XCTAssertTrue(observed.isEmpty, "没写文件就不该报变更，实际：\(observed)")
    }

    func testMissingObserverDoesNotBreakWrites() throws {
        CredentialStore.onMutation = nil
        try CredentialStore.save("s3cret", account: account)
        XCTAssertEqual(CredentialStore.read(account: account), "s3cret")
    }
}

final class PlainHTTPRetryOfferTests: XCTestCase {

    private func offer(allows: Bool = true, plain: Bool = false,
                       apiCode: Int? = nil, coreFailure: Bool = true) -> Bool {
        PlainHTTPRetryOffer.shouldOffer(allowsPlainHTTPChoice: allows, usesPlainHTTP: plain,
                                        coreApiCode: apiCode, isCoreFailure: coreFailure)
    }

    func testOffersWhenTransportNeverReachedTheDevice() {

        XCTAssertTrue(offer())
    }

    func testDoesNotOfferWhenTheDeviceAnsweredWithAnHTTPStatus() {

        XCTAssertFalse(offer(apiCode: 401))
        XCTAssertFalse(offer(apiCode: 404))
    }

    func testDoesNotOfferWhenAlreadyUsingPlainHTTP() {
        XCTAssertFalse(offer(plain: true))
    }

    func testDoesNotOfferForSynology() {

        XCTAssertFalse(offer(allows: false))
    }

    func testDoesNotOfferForNonAdapterFailures() {

        XCTAssertFalse(offer(coreFailure: false))
    }

    func testMessageKeepsTheCoreSentenceInFront() {
        let text = PlainHTTPRetryOffer.message(reason: "无法连接 WebDAV 服务（TLS 握手失败）")
        XCTAssertTrue(text.hasPrefix("无法连接 WebDAV 服务（TLS 握手失败）"),
                      "核心给的那句话必须原样留在最前面，不能在包装时丢掉")
        XCTAssertTrue(text.contains("明文 HTTP"))
        XCTAssertTrue(text.contains("不会替你自动"), "必须说清这不是自动降级")
    }
}

final class CredentialStoreCorruptionGuardTests: XCTestCase {

    private var directory: URL!

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("ff2-corrupt-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        CredentialStore.useDirectory(directory)
    }

    override func tearDownWithError() throws {
        CredentialStore.useDirectory(nil)
        try? FileManager.default.removeItem(at: directory)
    }

    private func writeRawFile(_ text: String) throws {
        try Data(text.utf8).write(to: CredentialStore.fileURL)
    }

    private func fileText() throws -> String {
        try String(contentsOf: CredentialStore.fileURL, encoding: .utf8)
    }

    private let intactJSON =
        "{\"version\":1,\"records\":{\"nas-source:aaa\":\"p1\",\"nas-source:bbb\":\"p2\",\"nas-source:ccc\":\"p3\"}}"

    private let truncatedJSON =
        "{\"version\":1,\"records\":{\"nas-source:aaa\":\"p1\",\"nas-source:bbb\":\"p2\",\"nas-source:c"

    func testSavingIntoAnIntactFileKeepsTheOtherRecords() throws {
        try writeRawFile(intactJSON)
        try CredentialStore.save("p4", account: "nas-source:ddd")
        let text = try fileText()
        for key in ["nas-source:aaa", "nas-source:bbb", "nas-source:ccc"] {
            XCTAssertTrue(text.contains(key), "原有凭据 \(key) 不该被保存动作挤掉")
        }
        XCTAssertEqual(CredentialStore.storedAccountCount, 4)
    }

    func testSaveRefusesToWriteWhenTheFileCannotBeDecoded() throws {
        try writeRawFile(truncatedJSON)
        let before = try fileText()
        XCTAssertThrowsError(try CredentialStore.save("p9", account: "nas-source:zzz")) { error in
            let message = (error as? LocalizedError)?.errorDescription ?? ""
            XCTAssertTrue(message.contains("凭据"), "错误要能被人看懂，实际：\(message)")
        }
        XCTAssertEqual(try fileText(), before, "读不出来的文件必须原样保留，绝不能被覆盖")
    }

    func testSaveRefusesToClobberCredentialsItCouldNotRead() throws {
        try writeRawFile(truncatedJSON)
        XCTAssertThrowsError(try CredentialStore.save("p9", account: "nas-source:zzz"))
        let text = try fileText()
        XCTAssertTrue(text.contains("nas-source:aaa"), "看不懂的文件里那两台的密码必须还在磁盘上")
        XCTAssertTrue(text.contains("nas-source:bbb"))
    }

    func testSaveRefusesToWriteWhenTheFileIsFromANewerVersion() throws {
        try writeRawFile("{\"version\":99,\"records\":{\"nas-source:aaa\":\"p1\"}}")
        let before = try fileText()
        XCTAssertThrowsError(try CredentialStore.save("p9", account: "nas-source:zzz"))
        XCTAssertEqual(try fileText(), before)
    }

    func testDeleteRefusesToWriteWhenTheFileCannotBeDecoded() throws {
        try writeRawFile(truncatedJSON)
        let before = try fileText()
        XCTAssertFalse(CredentialStore.delete(account: "nas-source:aaa"),
                       "读不出来时删除也必须失败，不能拿空表覆盖")
        XCTAssertEqual(try fileText(), before)
    }

    func testReadReturnsNilWhenTheFileCannotBeDecoded() throws {
        try writeRawFile(truncatedJSON)
        XCTAssertNil(CredentialStore.read(account: "nas-source:aaa"))
    }

    func testMissingFileIsStillWritable() throws {
        try CredentialStore.save("p1", account: "nas-source:aaa")
        XCTAssertEqual(CredentialStore.read(account: "nas-source:aaa"), "p1")
    }

    func testTheProblemIsExposedForTheInterfaceToReport() throws {
        try writeRawFile(truncatedJSON)
        _ = CredentialStore.read(account: "nas-source:aaa")
        XCTAssertEqual(CredentialStore.currentProblem, .undecodable)
    }

    func testNewerVersionIsReportedAsSuchNotAsAnEmptyStore() throws {
        try writeRawFile("{\"version\":99,\"records\":{\"nas-source:aaa\":\"p1\"}}")
        _ = CredentialStore.read(account: "nas-source:aaa")
        XCTAssertEqual(CredentialStore.currentProblem, .newerVersion(99))
    }

    func testIntactFileReportsNoProblem() throws {
        try writeRawFile(intactJSON)
        XCTAssertEqual(CredentialStore.storedAccountCount, 3)
        XCTAssertNil(CredentialStore.currentProblem)
    }

    func testProblemPersistsInsteadOfBeingRememberedAsEmpty() throws {
        try writeRawFile(truncatedJSON)
        XCTAssertEqual(CredentialStore.storedAccountCount, 0)
        XCTAssertNotNil(CredentialStore.currentProblem,
                        "读失败被记住成空表的话，下一次保存就会覆盖 —— 这正是要堵的")
    }

    func testRefusalMessageExplainsThatNothingWasWritten() throws {
        try writeRawFile(truncatedJSON)
        XCTAssertThrowsError(try CredentialStore.save("p9", account: "nas-source:zzz")) { error in
            let message = (error as? LocalizedError)?.errorDescription ?? ""
            XCTAssertTrue(message.contains("没有写入"), "必须说清没写入，实际：\(message)")
            XCTAssertFalse(message.contains("/Users"), "错误文案里不许出现本机路径")
        }
    }
}

final class CredentialStoreAtomicWriteTests: XCTestCase {

    private var directory: URL!

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("ff2-atomic-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        CredentialStore.useDirectory(directory)
    }

    override func tearDownWithError() throws {
        CredentialStore.useDirectory(nil)
        try? FileManager.default.removeItem(at: directory)
    }

    private func storeSourceCode() throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent(
            "Sources/FlashFindCore/FileSecretStore.swift"), encoding: .utf8)
        return source.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
    }

    func testStoreSourceScanActuallyReadsTheFile() throws {
        let code = try storeSourceCode()
        XCTAssertTrue(code.contains("public final class FileSecretStore"),
                      "没读到 FileSecretStore.swift，下面那条会假绿")
    }

    private func body(of name: String) throws -> String {
        let lines = try storeSourceCode().split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard let start = lines.firstIndex(where: { $0.contains("func " + name + "(") }) else {
            XCTFail("找不到函数 \(name)，相关断言会假绿"); return ""
        }
        var collected: [String] = []
        for line in lines[(start + 1)...] {
            if line == "    }" { break }
            collected.append(line)
        }
        return collected.joined(separator: "\n")
    }

    func testPersistDoesNotDeleteTheFileBeforeReplacingIt() throws {

        let persist = try body(of: "persist")
        XCTAssertFalse(persist.isEmpty, "没读到 persist，下面两条会假绿")
        XCTAssertFalse(persist.contains("removeItem(at: fileURL)"),
                       "写盘路径不许先删文件再放新的，中间有「文件不存在」的窗口")
        XCTAssertTrue(persist.contains("replaceItemAt"), "必须用原子替换，旧文件在替换完成前一直要在")
    }

    func testWholeFileRemovalIsOnlyForAnEmptiedStore() throws {
        let removal = try body(of: "removeStorageFile")
        XCTAssertFalse(removal.isEmpty, "没读到 removeStorageFile，这条会假绿")
        XCTAssertTrue(removal.contains("fileExists"),
                      "删之前先确认文件在；无脑 removeItem 会把失败伪装成成功")
        let caller = try coreSourceCode("CredentialStore.swift")
        let confirmed = caller.split(separator: "\n").map(String.init)
            .firstIndex { $0.contains("func confirmCredentialVerified") } != nil
        XCTAssertTrue(confirmed)

        XCTAssertTrue(caller.contains("file.allAccounts().isEmpty"),
                      "只有确认还能读到、且记录已空，才允许删掉整个凭据文件")
    }

    private func coreSourceCode(_ name: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(
            "Sources/FlashFindCore/" + name), encoding: .utf8)
    }

    func testOverwritingKeepsPermissionsAndLeavesNoTempFile() throws {
        try CredentialStore.save("p1", account: "nas-source:aaa")
        try CredentialStore.save("p2", account: "nas-source:aaa")
        XCTAssertEqual(CredentialStore.read(account: "nas-source:aaa"), "p2")
        let attributes = try FileManager.default.attributesOfItem(atPath: CredentialStore.fileURL.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            .filter { $0.hasSuffix(".tmp") }
        XCTAssertTrue(leftovers.isEmpty, "临时文件不许残留，实际：\(leftovers)")
    }
}
