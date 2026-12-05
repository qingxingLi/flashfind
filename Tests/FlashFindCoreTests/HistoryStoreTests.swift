import XCTest
@testable import FlashFindCore
import CSQLite

final class HistoryStoreTests: XCTestCase {

    private var scratch: URL!

    override func setUpWithError() throws {
        scratch = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("ff2-hist-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: scratch)
    }

    private func makeStore() throws -> HistoryStore {
        try HistoryStore(url: scratch.appendingPathComponent("ai-history.sqlite"))
    }

    private var base: Date { Date(timeIntervalSince1970: 1_800_000_000) }

    private func event(_ action: HistoryAction,
                       path: String,
                       source: String = "src_nas_work",
                       session: String = "sess-A",
                    at: Date? = nil) throws -> AccessEvent {
        AccessEvent(sessionID: session,
                    agentID: "flashfind-tests/0.0.0",
                    fileID: try FileID.make(sourceID: source, canonicalRelativePath: path),
                    sourceID: source,
                    action: action,
                    timestamp: at ?? base,
                    lastKnownRelativePath: path)
    }

    func testLocatedIsRecordedOncePerSessionPerFile() throws {
        let store = try makeStore()
        defer { store.close() }

        let event = try self.event(.located, path: "共享/预算.xlsx")
        for _ in 0..<5 { try store.recordLocated(event) }

        XCTAssertEqual(try store.count(), 1)
    }

    func testTwoHelperSessionsDoNotShareTheLocatedDedup() throws {
        let store = try makeStore()
        defer { store.close() }

        let path = "共享/预算.xlsx"
        try store.recordLocated(try event(.located, path: path, session: "sess-A"))
        try store.recordLocated(try event(.located, path: path, session: "sess-B"))

        XCTAssertEqual(try store.count(), 2, "不同 session 必须各记一条")
    }

    func testDifferentFilesAreRecordedSeparately() throws {
        let store = try makeStore()
        defer { store.close() }

        for index in 0..<4 {
            try store.recordLocated(try event(.located, path: "共享/文件\(index).pdf"))
        }
        XCTAssertEqual(try store.count(), 4)
    }

    func testMetadataIsRecordedEveryTime() throws {
        let store = try makeStore()
        defer { store.close() }

        let event = try self.event(.metadata, path: "共享/预算.xlsx")
        for _ in 0..<5 { try store.recordMetadata(event) }

        XCTAssertEqual(try store.count(), 5)
    }

    func testLocatedAndMetadataCoexist() throws {
        let store = try makeStore()
        defer { store.close() }

        let path = "共享/预算.xlsx"
        try store.recordLocated(try event(.located, path: path))
        for _ in 0..<3 { try store.recordMetadata(try event(.metadata, path: path)) }

        XCTAssertEqual(try store.count(), 4)
    }

    func testRecentIsNewestFirst() throws {
        let store = try makeStore()
        defer { store.close() }

        try store.recordLocated(try event(.located, path: "共享/旧.pdf", at: base.addingTimeInterval(-100)))
        try store.recordLocated(try event(.located, path: "共享/新.pdf", at: base))
        try store.recordLocated(try event(.located, path: "共享/中.pdf", at: base.addingTimeInterval(-50)))

        let paths = try store.recent(limit: 10).map(\.lastKnownRelativePath)
        XCTAssertEqual(paths, ["共享/新.pdf", "共享/中.pdf", "共享/旧.pdf"])
    }

    func testRecentHonoursTheSourceFilter() throws {
        let store = try makeStore()
        defer { store.close() }

        try store.recordLocated(try event(.located, path: "共享/A.pdf", source: "src_nas_work"))
        try store.recordLocated(try event(.located, path: "归档/B.pdf", source: "src_nas_archive"))

        let only = try store.recent(limit: 10, sourceIDs: ["src_nas_archive"])
        XCTAssertEqual(only.map(\.sourceID), ["src_nas_archive"])
    }

    func testRecentHonoursWithinDays() throws {
        let store = try makeStore()
        defer { store.close() }

        try store.recordLocated(try event(.located, path: "共享/三天前.pdf", at: base.addingTimeInterval(-3 * 86_400)))
        try store.recordLocated(try event(.located, path: "共享/十天前.pdf", at: base.addingTimeInterval(-10 * 86_400)))

        let week = try store.recent(limit: 10, withinDays: 7, now: base)
        XCTAssertEqual(week.map(\.lastKnownRelativePath), ["共享/三天前.pdf"])

        let all = try store.recent(limit: 10, now: base)
        XCTAssertEqual(all.count, 2, "不传 within_days 不该把老事件筛掉")
    }

    func testRecentLimitBoundsTheCandidateSet() throws {
        let store = try makeStore()
        defer { store.close() }

        for index in 0..<10 {
            try store.recordLocated(try event(.located, path: "共享/文件\(index).pdf"))
        }
        XCTAssertEqual(try store.recent(limit: 3).count, 3)
    }

    func testPruneDropsEventsOlderThanNinetyDays() throws {
        let store = try makeStore()
        defer { store.close() }

        try store.recordLocated(try event(.located, path: "共享/新鲜.pdf", at: base))
        try store.recordLocated(try event(.located, path: "共享/正好九十天.pdf",
                                        at: base.addingTimeInterval(-90 * 86_400)))
        try store.recordLocated(try event(.located, path: "共享/九十一天前.pdf",
                                          at: base.addingTimeInterval(-91 * 86_400)))

        let removed = try store.prune(now: base)
        XCTAssertEqual(removed, 1, "只有超 90 天的那一条该被删")
        let paths = try store.recent(limit: 10).map(\.lastKnownRelativePath)
        XCTAssertTrue(paths.contains("共享/正好九十天.pdf"), "边界值要保留（>=）")
        XCTAssertFalse(paths.contains("共享/九十一天前.pdf"))
    }

    func testPruneKeepsAtMostTwentyThousand() throws {
        let store = try makeStore()
        defer { store.close() }

        let total = HistoryStore.maxEvents + 50
        for index in 0..<total {

            try store.recordLocated(try event(.located,
                                              path: "共享/文件\(index).pdf",
                                              at: base.addingTimeInterval(Double(index))))
        }
        XCTAssertEqual(try store.count(), total)

        try store.prune(now: base.addingTimeInterval(Double(total)))

        let kept = try store.recent(limit: HistoryStore.maxEvents + 10)
        XCTAssertEqual(kept.count, HistoryStore.maxEvents)

        XCTAssertEqual(kept.first?.lastKnownRelativePath, "共享/文件\(total - 1).pdf")
    }

    func testPruneIsIdempotent() throws {
        let store = try makeStore()
        defer { store.close() }

        try store.recordLocated(try event(.located, path: "共享/保留.pdf", at: base))
        XCTAssertEqual(try store.prune(now: base), 0)
        XCTAssertEqual(try store.prune(now: base), 0)
        XCTAssertEqual(try store.count(), 1)
    }

    func testTheRowCarriesExactlyEightColumns() throws {
        let columns = Self.columns(of: HistoryStore.schemaSQL)
        XCTAssertEqual(columns, ["id", "session_id", "agent_id", "file_id", "source_id",
                                 "action", "timestamp", "last_known_relative_path"],
                   "access_event 的列闭集变了：\(columns)")
    }

    func testTheRowCarriesNoSizeOrTimeSnapshot() throws {
        let schema = HistoryStore.schemaSQL
        XCTAssertFalse(schema.contains("size_at_access"),
                       "History 不该存 size 快照：要大小就调 get_metadata")
        XCTAssertFalse(schema.contains("mtime_at_access"),
                       "History 不该存 mtime 快照：要时间就调 get_metadata")
    }

    func testTheActionSetIsExactlyLocatedAndMetadata() {
        XCTAssertEqual(Set(HistoryAction.allCases.map(\.rawValue)), ["located", "metadata"])
    }

    func testAnAbsolutePathIsRejected() throws {
        let store = try makeStore()
        defer { store.close() }

        let event = AccessEvent(sessionID: "sess-A",
                                agentID: "flashfind-tests/0.0.0",
                                fileID: try FileID.make(sourceID: "src_nas_work",
                                                         canonicalRelativePath: "共享/预算.xlsx"),
                                sourceID: "src_nas_work",
                                action: .located,
                                timestamp: base,
                                lastKnownRelativePath: "/Volumes/共享/预算.xlsx")
        XCTAssertThrowsError(try store.recordLocated(event)) { error in
            XCTAssertEqual(error as? HistoryStoreError, .unsafePath)
        }
        XCTAssertEqual(try store.count(), 0)
    }

    func testATraversalIsRejected() throws {
        let store = try makeStore()
        defer { store.close() }

        let event = AccessEvent(sessionID: "sess-A",
                                agentID: "flashfind-tests/0.0.0",
                                fileID: try FileID.make(sourceID: "src_nas_work",
                                                         canonicalRelativePath: "共享/预算.xlsx"),
                                sourceID: "src_nas_work",
                                action: .metadata,
                                timestamp: base,
                                lastKnownRelativePath: "共享/../私密.pdf")
        XCTAssertThrowsError(try store.recordMetadata(event)) { error in
            XCTAssertEqual(error as? HistoryStoreError, .unsafePath)
        }
        XCTAssertEqual(try store.count(), 0)
    }

    func testClearEmptiesEveryEvent() throws {
        let store = try makeStore()
        defer { store.close() }

        try store.recordLocated(try event(.located, path: "共享/A.pdf"))
        try store.clear()
        XCTAssertEqual(try store.count(), 0)
        XCTAssertTrue(try store.recent(limit: 10).isEmpty)
    }

    func testTheHistorySurvivesAReopen() throws {
        let url = scratch.appendingPathComponent("ai-history.sqlite")
        do {
            let store = try HistoryStore(url: url)
            try store.recordLocated(try event(.located, path: "共享/预算.xlsx"))
            store.close()
        }
        let reopened = try HistoryStore(url: url)
        defer { reopened.close() }
        XCTAssertEqual(try reopened.count(), 1)
    }

    func testConcurrentWritersDoNotLockEachOtherOut() async throws {
        let store = try makeStore()
        defer { store.close() }

        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<8 {
                group.addTask {
                    let event = try self.event(.located, path: "共享/文件\(index).pdf")
                    try store.recordLocated(event)
                    _ = try store.count()
                }
            }
        }
        XCTAssertEqual(try store.count(), 8)
    }

    func testEveryEntryPointGoesThroughOneSerialQueue() throws {
        let text = try code(of: "Sources/FlashFindCore/MCP/HistoryStore.swift")
        XCTAssertFalse(text.contains("NSLock"),
                       "串行队列已保证互斥，再加一把锁必然有一处是多余的")

        XCTAssertTrue(text.contains("SerialQueueBox<State>"),
                      "SQLite 状态必须装在串行队列盒子里")
        XCTAssertFalse(text.contains("DispatchQueue(label:"),
                       "队列由 SerialQueueBox 提供，Store 里不该再建一条")

        let entries = text.components(separatedBy: "db.sync").count - 1
        XCTAssertEqual(entries, 10, "有入口没走队列（或多了个入口没登记）：\(entries)")
    }

    private func code(of relativePath: String) throws -> String {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(relativePath)
        let source = try String(contentsOf: url, encoding: .utf8)
        return source.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
    }

    private static func columns(of schema: String) -> [String] {
        guard let open = schema.range(of: "access_event(") else { return [] }
        let rest = schema[open.upperBound...]
        guard let close = rest.firstIndex(of: ")") else { return [] }
        let body = rest[rest.startIndex..<close]
        return body
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.hasPrefix("UNIQUE") }
            .compactMap { line in
                let parts = line.split(separator: " ")
                return parts.isEmpty ? nil : String(parts[0])
            }
    }
}
