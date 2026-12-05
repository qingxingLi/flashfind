import XCTest
@testable import FlashFindCore

final class SearchHistoryTests: XCTestCase {

    func testStartsEmpty() {
        XCTAssertTrue(SearchHistory().isEmpty)
        XCTAssertTrue(SearchHistory(queries: []).isEmpty)
    }

    func testRecordingPutsTheNewestFirst() {
        let history = SearchHistory().recording("报告").recording("发票")
        XCTAssertEqual(history.queries, ["发票", "报告"], "最新的一条在最前")
    }

    func testRecordingSameQueryMovesItToFrontInsteadOfDuplicating() {
        let history = SearchHistory().recording("报告").recording("发票").recording("报告")
        XCTAssertEqual(history.queries, ["报告", "发票"])
    }

    func testRecordingDeduplicatesCaseInsensitivelyKeepingLatestSpelling() {
        let history = SearchHistory().recording("pdf").recording("PDF")
        XCTAssertEqual(history.queries, ["PDF"])
    }

    func testBlankQueriesAreNotRecorded() {
        let history = SearchHistory().recording("   ").recording("")
        XCTAssertTrue(history.isEmpty, "空白不该占一格历史")
    }

    func testQueriesAreTrimmedAndCapped() {
        let history = SearchHistory().recording("  报告  ")
        XCTAssertEqual(history.queries, ["报告"], "首尾空白要去掉，否则重搜时词是脏的")

        let long = String(repeating: "长", count: 500)
        let capped = SearchHistory().recording(long)
        XCTAssertEqual(capped.queries.first?.count, SearchHistory.maxQueryLength)
    }

    func testOnlyTwentyQueriesAreKeptNewestFirst() {
        var history = SearchHistory()
        for index in 0..<25 { history = history.recording("q\(index)") }
        XCTAssertEqual(history.queries.count, SearchHistory.limit)
        XCTAssertEqual(history.queries.first, "q24", "最新的还在")
        XCTAssertEqual(history.queries.last, "q5", "最老的被截掉")
    }

    func testRemovingAndClearing() {
        let history = SearchHistory(queries: ["a", "b", "c"])
        XCTAssertEqual(history.removing("b").queries, ["a", "c"])
        XCTAssertTrue(history.cleared().isEmpty)
    }

    func testLoadingSanitizesStoredValues() {
        let preferences = InMemoryClientPreferences(values: [
            SearchHistory.storageKey: [" 报告 ", "", "报告", "发票"]
        ])
        let history = SearchHistory.load(from: preferences)
        XCTAssertEqual(history.queries, ["报告", "发票"])
    }

    func testSaveAndLoadRoundTrip() {
        let preferences = InMemoryClientPreferences()
        SearchHistory().recording("报告").recording("发票").save(to: preferences)
        XCTAssertEqual(SearchHistory.load(from: preferences).queries, ["发票", "报告"])
    }

    func testContentSearchDefaultsToOffAndDistinguishesUnsetFromFalse() {
        XCTAssertFalse(ContentSearchPreference.resolve(stored: nil), "没设过 = 关")
        XCTAssertFalse(ContentSearchPreference.resolve(stored: false))
        XCTAssertTrue(ContentSearchPreference.resolve(stored: true))
        XCTAssertFalse(ContentSearchPreference.resolve(stored: "true"), "类型不对就退回默认，不去猜")
    }
}
