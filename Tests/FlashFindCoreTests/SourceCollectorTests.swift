import XCTest
@testable import FlashFindCore

final class SourceCollectorTests: XCTestCase {
    private func event(_ state: ProviderSearchState, rows: Int = 0,
                       incomplete: Bool = false, id: UUID = UUID()) -> ProviderEvent {
        let results = (0..<rows).map { index in
            SearchResult(id: "r\(index)", name: "f\(index)", relativePath: "/f\(index)",
                         sourceID: "s", sourceName: "S", kind: "file", size: nil, localURL: nil)
        }
        return ProviderEvent(queryID: id, sourceID: "s", results: results,
                             state: state, resultsIncomplete: incomplete)
    }

    func testTerminalFinalizesAndSecondTerminalIsIgnored() async {
        let collector = SourceCollector()
        collector.record(event(.searching, rows: 2))
        collector.record(event(.completed, rows: 1))
        collector.record(event(.failed, rows: 99))
        let snapshot = await collector.wait(budget: 5)
        XCTAssertEqual(snapshot.rows.count, 3, "两个批次都要在终态里")
        XCTAssertEqual(snapshot.state, .completed)
        XCTAssertFalse(snapshot.timedOut)
        XCTAssertFalse(snapshot.resultsIncomplete)
    }

    func testTimeoutResolvesWhenProviderNeverFinishes() async {
        let collector = SourceCollector()
        collector.record(event(.searching, rows: 1, incomplete: true))
        let started = Date()
        let snapshot = await collector.wait(budget: 0.05)
        XCTAssertTrue(snapshot.timedOut, "没有终态必须按超时收手")
        XCTAssertEqual(snapshot.state, .searching)
        XCTAssertTrue(snapshot.resultsIncomplete)
        XCTAssertEqual(snapshot.rows.count, 1)
        XCTAssertLessThan(Date().timeIntervalSince(started), 2, "超时后要立刻返回")
    }

    func testWaitAfterTerminalReturnsImmediately() async {
        let collector = SourceCollector()
        collector.record(event(.completed, rows: 1))
        let started = Date()
        let snapshot = await collector.wait(budget: 5)
        XCTAssertEqual(snapshot.state, .completed)
        XCTAssertLessThan(Date().timeIntervalSince(started), 1)
    }
}
