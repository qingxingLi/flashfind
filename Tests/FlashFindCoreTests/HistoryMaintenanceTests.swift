import XCTest
@testable import FlashFindCore

final class HistoryMaintenanceTests: XCTestCase {

    private var scratch: URL!

    private let base = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUpWithError() throws {
        scratch = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("ff2-maint-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: scratch)
    }

    private func makeStore() throws -> HistoryStore {
        try HistoryStore(url: scratch.appendingPathComponent("ai-history.sqlite"))
    }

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

    func testTheFirstRunPrunesForReal() throws {
        let store = try makeStore()
        defer { store.close() }

        try store.recordLocated(try event(.located, path: "共享/新鲜.pdf", at: base))
        try store.recordLocated(try event(.located, path: "共享/一年前.pdf",
                                          at: base.addingTimeInterval(-400 * 86_400)))

        let maintenance = HistoryMaintenance(store: store)
        XCTAssertTrue(maintenance.runIfNeeded(now: base), "首次该跑")
        XCTAssertEqual(try store.count(), 1, "超 90 天的那一条该被删掉")
    }

    func testTheSecondRunOnTheSameDayTouchesNothing() throws {
        let store = try makeStore()
        defer { store.close() }

        let maintenance = HistoryMaintenance(store: store)
        XCTAssertTrue(maintenance.runIfNeeded(now: base), "当天第一次该跑")

        store.close()
        XCTAssertFalse(maintenance.runIfNeeded(now: base.addingTimeInterval(60)),
                       "同一天第二次必须是空操作：它不该去碰数据库")
        XCTAssertFalse(maintenance.runIfNeeded(now: base.addingTimeInterval(86_399)),
                       "差一秒不到一天也还是同一天")
    }

    func testANewDayOpensTheGateAgain() throws {
        let store = try makeStore()
        defer { store.close() }

        let maintenance = HistoryMaintenance(store: store)
        XCTAssertTrue(maintenance.runIfNeeded(now: base))
        XCTAssertFalse(maintenance.runIfNeeded(now: base.addingTimeInterval(60)))
        XCTAssertTrue(maintenance.runIfNeeded(now: base.addingTimeInterval(86_400)),
                      "正好过一天该再跑一次（边界是严格小于）")
    }

    func testNoHistoryStoreIsNotAFailure() {
        let maintenance = HistoryMaintenance(store: nil)
        XCTAssertTrue(maintenance.runIfNeeded(now: base))
        XCTAssertFalse(maintenance.runIfNeeded(now: base.addingTimeInterval(10)),
                       "有没有库都不改变闸门本身的节律")
    }

    func testABrokenStoreDoesNotThrow() throws {
        let store = try makeStore()
        store.close()

        let maintenance = HistoryMaintenance(store: store)
        XCTAssertTrue(maintenance.runIfNeeded(now: base), "跑过一次就算跑过，不因失败而反复重试")
    }
}
