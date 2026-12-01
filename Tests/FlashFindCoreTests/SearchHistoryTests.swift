import XCTest
@testable import FlashFindCore

/// 搜索历史：只存查询词、移到最前、上限 20、大小写同一条。
///
/// 为什么值得单测：历史是**唯一**会被写进用户 defaults 且内容他自己也没看过的
/// 东西。多存一条路径、少去一次重、上限算错，都不会报错，只会「越用越怪」。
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

    /// 大小写不同视作同一条，但**保留最后一次的写法**（用户怎么打的就怎么记）。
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

    /// 读盘时也要规整：旧版本或手改过的 defaults 里可能有重复、空串、超长。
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

    // MARK: - 「也搜索文件内容」的默认值

    func testContentSearchDefaultsToOffAndDistinguishesUnsetFromFalse() {
        XCTAssertFalse(ContentSearchPreference.resolve(stored: nil), "没设过 = 关")
        XCTAssertFalse(ContentSearchPreference.resolve(stored: false))
        XCTAssertTrue(ContentSearchPreference.resolve(stored: true))
        XCTAssertFalse(ContentSearchPreference.resolve(stored: "true"), "类型不对就退回默认，不去猜")
    }
}
