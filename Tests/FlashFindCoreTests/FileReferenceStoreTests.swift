import XCTest
import CSQLite
@testable import FlashFindCore

final class FileReferenceStoreTests: XCTestCase {

    private var directory: URL!

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("ff2-file-reference-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeStore() throws -> FileReferenceStore {
        try FileReferenceStore(url: directory.appendingPathComponent("ai-file-reference.sqlite"))
    }

    private func reference(_ path: String, source: String = "nas_1") throws -> FileReference {
        FileReference(fileID: try FileID.make(sourceID: source, canonicalRelativePath: path),
                      sourceID: source,
                      canonicalRelativePath: path)
    }

    private func corruptRow(at url: URL, fileID: FileID, to path: String) throws {
        var handle: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &handle), SQLITE_OK)
        guard let handle else { return XCTFail("打不开库") }
        defer { sqlite3_close(handle) }
        var statement: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(handle,
                                          "UPDATE file_reference SET canonical_relative_path=? WHERE file_id=?",
                                          -1, &statement, nil), SQLITE_OK)
        guard let statement else { return XCTFail("prepare 失败") }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(statement, 1, path, -1, transient)
        sqlite3_bind_text(statement, 2, fileID.value, -1, transient)
        XCTAssertEqual(sqlite3_step(statement), SQLITE_DONE)
    }

    private func queryPlan(at url: URL, sql: String) throws -> String {
        var handle: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &handle), SQLITE_OK)
        guard let handle else { throw FileReferenceStoreError.storage("打不开库") }
        defer { sqlite3_close(handle) }
        var statement: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(handle, "EXPLAIN QUERY PLAN " + sql, -1, &statement, nil), SQLITE_OK)
        guard let statement else { throw FileReferenceStoreError.storage("prepare 失败") }
        defer { sqlite3_finalize(statement) }
        var detail: [String] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            if let text = sqlite3_column_text(statement, 3) {
                detail.append(String(cString: text))
            }
        }
        return detail.joined(separator: " | ")
    }

    private func sourceText(_ relativePath: String) throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<3 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
    }

    private func codeOnly(_ source: String) -> String {
        source.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
    }

    func testTheTableHasExactlyTheThreeFrozenColumns() throws {

        let pattern = try NSRegularExpression(pattern: #"^\s*([a-z_]+)\s+TEXT\s"#, options: [.anchorsMatchLines])
        let sql = FileReferenceStore.schemaSQL
        let range = NSRange(sql.startIndex..., in: sql)
        let columns = Set(pattern.matches(in: sql, range: range).compactMap { match -> String? in
            Range(match.range(at: 1), in: sql).map { String(sql[$0]) }
        })
        XCTAssertEqual(columns, ["file_id", "source_id", "canonical_relative_path"],
                       "列名闭集变了：这不是「多加一列」，是把 metadata 缓存或 History 偷带进来")

        let normalized = sql.replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "  ", with: " ")
        XCTAssertTrue(normalized.contains("file_id TEXT PRIMARY KEY"), normalized)
        XCTAssertTrue(normalized.contains("source_id TEXT NOT NULL"), normalized)
        XCTAssertTrue(normalized.contains("canonical_relative_path TEXT NOT NULL"), normalized)
        XCTAssertTrue(normalized.contains("UNIQUE(source_id, canonical_relative_path)"), normalized)
    }

    func testTheTableDoesNotSmuggleInMetadataOrHistoryColumns() throws {
        let sql = FileReferenceStore.schemaSQL.lowercased()
        for forbidden in ["kind", "size", "mtime", "modified", "last_seen", "name",
                          "prompt", "query", "agent", "session", "absolute", "password", "token"] {
            XCTAssertFalse(sql.contains(forbidden), "表里出现了 \(forbidden)——这一列的现行用途是什么？")
        }
    }

    func testItStoresAndLooksUpTheSameTriple() throws {
        let store = try makeStore()
        defer { store.close() }
        let entry = try reference("共享/报告/预算.xlsx")
        try store.register(entry)

        let found = try XCTUnwrap(try store.lookup(entry.fileID))
        XCTAssertEqual(found, entry)
        XCTAssertEqual(try store.count(), 1)
    }

    func testAnUnknownIDIsNilInsteadOfAnError() throws {
        let store = try makeStore()
        defer { store.close() }
        let stranger = try FileID.make(sourceID: "nas_9", canonicalRelativePath: "从未/见过.txt")
        XCTAssertNil(try store.lookup(stranger), "「表里没有」必须是 nil（→ file_not_found），不是 storage 错误")
    }

    func testTheSameReferenceRegisteredTwiceStaysOneRow() throws {
        let store = try makeStore()
        defer { store.close() }
        let entry = try reference("a/b.txt")
        try store.register(entry)
        try store.register(entry)
        try store.registerAll([entry, entry])
        XCTAssertEqual(try store.count(), 1, "同一个 id 重复登记不该长行")
        XCTAssertEqual(try store.lookup(entry.fileID), entry)
    }

    func testAnUnsafePathIsRejectedInsteadOfRepaired() throws {
        let store = try makeStore()
        defer { store.close() }

        let unsafe = ["/绝对/路径.txt", "a/../b.txt", "a//b.txt", "a/b/", "./a.txt", "", "a/./b.txt"]
        for path in unsafe {

            let fake = try XCTUnwrap(FileID.parse(FileID.prefix + String(repeating: "0", count: FileID.hexLength)))
            XCTAssertThrowsError(try store.register(FileReference(fileID: fake, sourceID: "nas_1",
                                                                 canonicalRelativePath: path)),
                                 "不安全路径被写进去了：\(path)") { error in
                XCTAssertEqual(error as? FileReferenceStoreError, .unsafePath, path)
            }
        }
        XCTAssertEqual(try store.count(), 0)

        let repaired = try FileID.make(sourceID: "nas_1", canonicalRelativePath: "b.txt")
        XCTAssertNil(try store.lookup(repaired), "Store 修复了路径——它只该验证")
    }

    func testAnIDThatDoesNotBelongToThePathIsRejected() throws {
        let store = try makeStore()
        defer { store.close() }
        let other = try FileID.make(sourceID: "nas_1", canonicalRelativePath: "真实/另一个.txt")
        XCTAssertThrowsError(try store.register(FileReference(fileID: other, sourceID: "nas_1",
                                                             canonicalRelativePath: "借来的/路径.txt"))) { error in
            XCTAssertEqual(error as? FileReferenceStoreError, .identityMismatch)
        }

        let entry = try reference("a/b.txt")
        XCTAssertThrowsError(try store.register(FileReference(fileID: entry.fileID, sourceID: "nas_2",
                                                             canonicalRelativePath: entry.canonicalRelativePath))) { error in
            XCTAssertEqual(error as? FileReferenceStoreError, .identityMismatch)
        }
        XCTAssertEqual(try store.count(), 0)
    }

    func testTheStoreNeverCallsTheCanonicalizer() throws {
        let code = codeOnly(try sourceText("Sources/FlashFindCore/MCP/FileReferenceStore.swift"))
        XCTAssertFalse(code.contains("RelativePath.canonical"),
                       "Store 调用了 canonical()——验证变成了修复（§3.2.1.1 的反例）")
        XCTAssertTrue(code.contains("RelativePath.isSafe"), "连安全校验都没有了")

        let validateCalls = code.components(separatedBy: "Self.validate(").count - 1
        XCTAssertEqual(validateCalls, 2, "validate 必须被写了的那一条与读回的那一条各调一次")
    }

    func testANonCanonicalUnicodeFormRoundTripsByteForByte() throws {

        let nfd = "报告/预算-café".decomposedStringWithCanonicalMapping + ".xlsx"
        let nfc = nfd.precomposedStringWithCanonicalMapping

        XCTAssertNotEqual(Array(nfd.utf8), Array(nfc.utf8), "这个用例依赖两种组合形式的字节不同")

        let store = try makeStore()
        defer { store.close() }
        try store.register(try reference(nfd))
        XCTAssertEqual(try store.count(), 1)
        let found = try XCTUnwrap(try store.lookup(try FileID.make(sourceID: "nas_1", canonicalRelativePath: nfc)))
        XCTAssertEqual(Array(found.canonicalRelativePath.utf8), Array(nfd.utf8),
                       "Store 不该替调用方改写字节形态")
    }

    func testALookupRefusesACorruptRowInsteadOfHandingOutThePath() throws {
        let entry = try reference("允许共享/正常.txt")
        let url = directory.appendingPathComponent("ai-file-reference.sqlite")
        do {
            let store = try FileReferenceStore(url: url)
            try store.register(entry)
            store.close()
        }
        try corruptRow(at: url, fileID: entry.fileID, to: "../../etc/passwd")

        let store = try FileReferenceStore(url: url)
        defer { store.close() }
        XCTAssertThrowsError(try store.lookup(entry.fileID), "把坏路径原样交出去了") { error in
            XCTAssertEqual(error as? FileReferenceStoreError, .corruptRow)
        }
    }

    func testACorruptRowThatNoLongerMatchesItsIDIsAlsoRefused() throws {
        let entry = try reference("允许共享/正常.txt")
        let url = directory.appendingPathComponent("ai-file-reference.sqlite")
        do {
            let store = try FileReferenceStore(url: url)
            try store.register(entry)
            store.close()
        }

        try corruptRow(at: url, fileID: entry.fileID, to: "允许共享/另一个文件.txt")

        let store = try FileReferenceStore(url: url)
        defer { store.close() }
        XCTAssertThrowsError(try store.lookup(entry.fileID)) { error in
            XCTAssertEqual(error as? FileReferenceStoreError, .corruptRow)
        }
    }

    func testRegisterAllWritesTheWholeBatch() throws {
        let store = try makeStore()
        defer { store.close() }
        let batch = try (1...5).map { try reference("批量/\($0).txt") }
        try store.registerAll(batch)
        XCTAssertEqual(try store.count(), 5)
        for entry in batch { XCTAssertEqual(try store.lookup(entry.fileID), entry) }
    }

    func testOneBadEntryRollsBackTheWholeBatch() throws {
        let store = try makeStore()
        defer { store.close() }
        let good = try (1...3).map { try reference("好/\($0).txt") }
        let fake = try XCTUnwrap(FileID.parse(FileID.prefix + String(repeating: "0", count: FileID.hexLength)))
        let bad = FileReference(fileID: fake, sourceID: "nas_1", canonicalRelativePath: "../逃逸.txt")

        XCTAssertThrowsError(try store.registerAll(good + [bad]))
        XCTAssertEqual(try store.count(), 0, "写了一半：调用方无法从返回值上知道哪些 id 能查")

        try store.registerAll(good)
        XCTAssertEqual(try store.count(), 3)
    }

    func testAnEmptyBatchIsANoOpInsteadOfAnEmptyTransaction() throws {
        let store = try makeStore()
        defer { store.close() }
        XCTAssertNoThrow(try store.registerAll([]))
        XCTAssertEqual(try store.count(), 0)
    }

    func testTheStoreFileLivesBesideTheAppButIsNotTheHistoryFile() throws {
        let home = URL(fileURLWithPath: "/Users/example")
        let url = FileReferenceStorePath.standard(home: home)
        XCTAssertEqual(url.path,
                       "/Users/example/Library/Application Support/FlashFind2/ai-file-reference.sqlite")
        XCTAssertFalse(url.lastPathComponent.contains("history"),
                       "映射表与 History 生命周期不同：用户清空 AI 历史不该顺手清掉 id 解析能力")
        XCTAssertNotEqual(FileReferenceStorePath.standard(home: home).lastPathComponent,
                          AuthoritySocketPath.fileName)
    }

    func testTheDirectoryAndTheFileAreNotReadableByOtherAccounts() throws {
        let store = try makeStore()
        defer { store.close() }
        let file = try FileManager.default.attributesOfItem(atPath: store.url.path)
        XCTAssertEqual((file[.posixPermissions] as? NSNumber)?.intValue, 0o600)

        _ = try store.count()
        let reopened = try makeStore()
        reopened.close()
        let dir = try FileManager.default.attributesOfItem(atPath: directory.path)
        XCTAssertEqual((dir[.posixPermissions] as? NSNumber)?.intValue, 0o700)
    }

    func testAFailureToOpenTheStoreIsNotSilentlyTreatedAsEmpty() throws {

        let blocked = directory.appendingPathComponent("blocked")
        try Data("not a directory".utf8).write(to: blocked)
        XCTAssertThrowsError(try FileReferenceStore(url: blocked.appendingPathComponent("store.sqlite")))
    }

    func testTheStoreKnowsNothingAboutHistorySearchOrCredentials() throws {
        let code = codeOnly(try sourceText("Sources/FlashFindCore/MCP/FileReferenceStore.swift"))
        for forbidden in ["HistoryStore", "ai-history", "SearchResult", "LocateResponse",
                          "SecretStore", "credentials", "prompt", "agentID", "sessionID",
                          "localURL", "absolutePath", "FileManager.default.contents"] {
            XCTAssertFalse(code.contains(forbidden), "Store 里出现了 \(forbidden)——它已经越界了")
        }

        XCTAssertTrue(code.contains("func register(_ reference: FileReference)"))
        XCTAssertTrue(code.contains("func lookup(_ fileID: FileID)"))
    }

    func testLookupIsAPrimaryKeySeekNotATableScan() throws {
        let store = try makeStore()
        defer { store.close() }
        try store.register(try reference("查/计划.txt"))
        let plan = try queryPlan(at: store.url, sql:
            "SELECT source_id, canonical_relative_path FROM \(FileReferenceStore.tableName) WHERE file_id='x'")
        XCTAssertTrue(plan.contains("USING"), "查询没走索引：\(plan)")
        XCTAssertFalse(plan.uppercased().contains("SCAN \(FileReferenceStore.tableName.uppercased())"),
                       "全表扫描：\(plan)")
    }

    func testAnExistingMappingIsNeverOverwritten() throws {
        let entry = try reference("允许共享/原文件.txt", source: "nas_1")
        let store = try makeStore()
        defer { store.close() }
        try store.register(entry)

        try overwriteRow(at: store.url, fileID: entry.fileID,
                         sourceID: "nas_2", path: "别处/另一个.txt")

        let sameID = FileReference(fileID: entry.fileID,
                                   sourceID: "nas_1",
                                   canonicalRelativePath: "允许共享/原文件.txt")
        XCTAssertThrowsError(try store.register(sameID)) { error in
            XCTAssertEqual(error as? FileReferenceStoreError, .conflictingMapping)
        }

        let stored = try overwriteReading(store, entry.fileID)
        XCTAssertNil(stored, "冲突之后旧行被改掉了")
    }

    func testOneConflictRollsBackTheWholeBatch() throws {
        let entry = try reference("允许共享/原文件.txt", source: "nas_1")
        let store = try makeStore()
        defer { store.close() }
        try store.register(entry)
        try overwriteRow(at: store.url, fileID: entry.fileID,
                         sourceID: "nas_2", path: "别处/另一个.txt")

        let fine = try reference("允许共享/新文件.txt", source: "nas_1")
        XCTAssertThrowsError(try store.registerAll([fine, entry]))
        XCTAssertEqual(try store.count(), 1, "冲突时连前面那条也不该留下")
    }

    func testTheFirstByteFormWinsAndTheSecondIsNotAnError() throws {

        let nfc = "报告/café.txt"
        let nfd = nfc.decomposedStringWithCanonicalMapping
        XCTAssertNotEqual(nfc.utf8.count, nfd.utf8.count, "这个用例依赖两种形态真的不同")
        let id = try FileID.make(sourceID: "nas_1", canonicalRelativePath: nfc)

        let store = try makeStore()
        defer { store.close() }
        try store.register(FileReference(fileID: id, sourceID: "nas_1", canonicalRelativePath: nfc))
        try store.register(FileReference(fileID: id, sourceID: "nas_1", canonicalRelativePath: nfd))
        XCTAssertEqual(try store.count(), 1)

        let stored = try XCTUnwrap(store.lookup(id)?.canonicalRelativePath)
        XCTAssertEqual(Array(stored.utf8), Array(nfc.utf8), "先写的那串字节不该被改写")
        XCTAssertEqual(stored.utf8.count, nfc.utf8.count, "先写的那串字节不该被改写")
    }

    func testRegisteringTheSameReferenceTwiceIsIdempotent() throws {
        let entry = try reference("允许共享/原文件.txt")
        let store = try makeStore()
        defer { store.close() }
        try store.register(entry)
        try store.register(entry)
        XCTAssertEqual(try store.count(), 1)
    }

    func testThereIsNoUpsertAnywhereInTheStore() throws {

        let code = codeOnly(try sourceText("Sources/FlashFindCore/MCP/FileReferenceStore.swift"))
        for forbidden in ["INSERT OR REPLACE", "REPLACE INTO", "DO UPDATE", "ON CONFLICT"] {
            XCTAssertFalse(code.uppercased().contains(forbidden.uppercased()),
                           "Store 里出现了 \(forbidden)：那会静默改写既有引用")
        }
    }

    func testEveryEntryPointGoesThroughOneSerialQueue() throws {
        let code = codeOnly(try sourceText("Sources/FlashFindCore/MCP/FileReferenceStore.swift"))
        XCTAssertTrue(code.contains("SerialQueueBox<State>"),
                      "SQLite 状态必须装在串行队列盒子里，而不是 Store 自己持有")
        XCTAssertFalse(code.contains("DispatchQueue(label:"),
                       "队列已经由 SerialQueueBox 提供，Store 里不该再建一条")
        XCTAssertFalse(code.contains("NSLock"), "已经有队列了还要锁，必然有一处是多余的")
        XCTAssertTrue(code.contains("private let db: SerialQueueBox<State>"),
                      "句柄与语句必须一起装在队列盒子里（只在盒内可见）")

        let syncCount = code.components(separatedBy: "db.sync").count - 1
        XCTAssertGreaterThanOrEqual(syncCount, 5, "有入口没走队列：\(syncCount)")
    }

    private func overwriteRow(at url: URL, fileID: FileID, sourceID: String, path: String) throws {
        var handle: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &handle), SQLITE_OK)
        guard let handle else { return XCTFail("打不开库") }
        defer { sqlite3_close(handle) }
        var statement: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(handle,
            "UPDATE file_reference SET source_id=?, canonical_relative_path=? WHERE file_id=?",
            -1, &statement, nil), SQLITE_OK)
        guard let statement else { return XCTFail("prepare 失败") }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(statement, 1, sourceID, -1, transient)
        sqlite3_bind_text(statement, 2, path, -1, transient)
        sqlite3_bind_text(statement, 3, fileID.value, -1, transient)
        XCTAssertEqual(sqlite3_step(statement), SQLITE_DONE)
    }

    private func overwriteReading(_ store: FileReferenceStore, _ fileID: FileID) throws -> String? {

        do {
            return try store.lookup(fileID)?.canonicalRelativePath
        } catch FileReferenceStoreError.corruptRow {
            return nil
        } catch FileReferenceStoreError.conflictingMapping {
            return nil
        }
    }
}
