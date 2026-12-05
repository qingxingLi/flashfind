import XCTest
@testable import FlashFindCore

final class SearchResultWindowTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_793_000_000)

    private func row(_ id: String, score: Double, name: String? = nil) -> SearchResult {
        var r = SearchResult(id: id, name: name ?? "\(id).pdf", relativePath: "/共享/\(id).pdf",
                             sourceID: "nas_x", sourceName: "测试 NAS",
                             kind: "file", size: nil, localURL: nil, rank: 4)
        r.score = score
        r.modifiedDate = now
        return r
    }


    func testLimitKeepsOnlyTheBestRowsButCountsEverything() {
        var window = SearchResultWindow(limit: 3)
        window.integrate((0..<10).map { row("id-\($0)", score: Double($0) / 10) })
        XCTAssertEqual(window.rows.count, 3, "上限就是上限：多余的不能进界面")
        XCTAssertEqual(window.rows.map(\.id), ["id-9", "id-8", "id-7"], "留下的是分最高的三条")
        XCTAssertEqual(window.totalMatched, 10, "总共匹配 10 条，不能因为截断就说成 3 条")
        XCTAssertTrue(window.isTruncated)
    }

    func testBetterRowsArrivingLaterStillMakeItIn() {
        var window = SearchResultWindow(limit: 3)
        window.integrate((0..<3).map { row("old-\($0)", score: 0.1) })
        XCTAssertEqual(window.rows.count, 3)
        window.integrate([row("better", score: 0.95)])
        XCTAssertEqual(window.rows.first?.id, "better")
        XCTAssertEqual(window.rows.count, 3, "进来一条就要挤掉一条，不能变成 4 条")
        XCTAssertEqual(window.totalMatched, 4)
    }

    func testWorseRowsArrivingLaterDoNotDisplaceAnything() {
        var window = SearchResultWindow(limit: 2)
        window.integrate([row("a", score: 0.9), row("b", score: 0.8)])
        window.integrate([row("c", score: 0.1)])
        XCTAssertEqual(window.rows.map(\.id), ["a", "b"])
        XCTAssertEqual(window.totalMatched, 3, "没进列表也要计入匹配总数")
    }


    func testDuplicateRowsDoNotInflateTheMatchedCount() {
        var window = SearchResultWindow(limit: 10)
        window.integrate([row("a", score: 0.5), row("b", score: 0.4)])
        window.integrate([row("a", score: 0.5), row("b", score: 0.4)])
        XCTAssertEqual(window.totalMatched, 2)
        XCTAssertEqual(window.rows.count, 2)
    }

    func testEmptyBatchChangesNothing() {
        var window = SearchResultWindow(limit: 5)
        window.integrate([row("a", score: 0.5)])
        let before = window
        window.integrate([])
        XCTAssertEqual(window, before)
    }


    func testResetClearsRowsCountAndSeenSet() {
        var window = SearchResultWindow(limit: 5)
        window.integrate((0..<8).map { row("id-\($0)", score: 0.1) })
        window.reset()
        XCTAssertEqual(window.rows.count, 0)
        XCTAssertEqual(window.totalMatched, 0)
        XCTAssertFalse(window.isTruncated)
        window.integrate([row("id-0", score: 0.2)])
        XCTAssertEqual(window.totalMatched, 1)
    }


    func testCaptionOnlyAppearsWhenTruncated() {
        XCTAssertNil(SearchResultLimit.caption(totalMatched: 120, shown: 120))
        XCTAssertNil(SearchResultLimit.caption(totalMatched: 0, shown: 0))
        let caption = SearchResultLimit.caption(totalMatched: 1374, shown: 200)
        XCTAssertEqual(caption, "共 1374 条匹配，已按匹配度与修改日期排好，先显示前 200 条")
        XCTAssertTrue(caption?.contains("1374") == true, "必须说出还有多少没显示")
    }

    func testDefaultLimitIsTwoHundred() {
        XCTAssertEqual(SearchResultLimit.perSearch, 200, "用户暂定 200；改这里就是改产品行为")
        XCTAssertEqual(SearchResultWindow().limit, 200)
        XCTAssertEqual(SearchResultLimit.step, SearchResultLimit.perSearch,
                       "「继续搜索」每次放多少与首批同值：手感才连续")
    }


    func testContinueSearchRevealsTheNextSliceOfTheSamePool() {
        var window = SearchResultWindow(limit: 3)
        window.integrate((0..<7).map { row("id-\($0)", score: Double($0) / 10) })
        XCTAssertEqual(window.rows.map(\.id), ["id-6", "id-5", "id-4"])
        XCTAssertTrue(window.canShowMore)

        XCTAssertTrue(window.showMore(step: 3))
        XCTAssertEqual(window.rows.map(\.id), ["id-6", "id-5", "id-4", "id-3", "id-2", "id-1"])
        XCTAssertEqual(window.hiddenCount, 1)

        XCTAssertTrue(window.showMore(step: 3))
        XCTAssertEqual(window.rows.count, 7, "取到最后一屏时正好等于候选数")
        XCTAssertFalse(window.canShowMore, "★ 候选取完了按钮就该消失，否则点了没反应")
        XCTAssertEqual(window.totalMatched, 7, "继续搜索不会改变匹配总数")
    }

    func testNoContinueOfferedWhenEverythingIsAlreadyShown() {
        var window = SearchResultWindow(limit: 200)
        window.integrate((0..<5).map { row("id-\($0)", score: 0.5) })
        XCTAssertFalse(window.canShowMore)
        XCTAssertFalse(window.showMore(), "没得放的时候返回 false，调用方就不该改界面")
    }

    func testResetAlsoForgetsTheExtraPages() {
        var window = SearchResultWindow(limit: 2)
        window.integrate((0..<5).map { row("id-\($0)", score: 0.5) })
        window.showMore(step: 2)
        window.reset()
        XCTAssertFalse(window.canShowMore)
        XCTAssertEqual(window.hiddenCount, 0)
        window.integrate([row("new", score: 0.9)])
        XCTAssertEqual(window.rows.count, 1, "清空之后 limit 还是 2，但池子里只有 1 条")
    }


    func testFixtureWindowDoesNotFakeATotal() {
        let window = SearchResultWindow.fixture([row("a", score: 0.9), row("b", score: 0.8)], limit: 10)
        XCTAssertEqual(window.rows.count, 2)
        XCTAssertEqual(window.totalMatched, 2)
        XCTAssertFalse(window.isTruncated)
    }

    func testRowsFollowTheSharedOrdering() {
        var window = SearchResultWindow(limit: 10)
        window.integrate([row("low", score: 0.1), row("high", score: 0.9), row("mid", score: 0.5)])
        XCTAssertEqual(window.rows.map(\.id), ["high", "mid", "low"])
        XCTAssertEqual(window.rows.map(\.id),
                       window.rows.sorted(by: SearchResultMerge.precedes).map(\.id))
    }


    func testScoringTwoThousandRowsStaysFast() {
        let now = Date()
        let rows: [SearchResult] = (0..<2000).map { index in
            let name = "季度报告-2026Q\(index % 4)-第\(index)版-best_seller_report.pdf"
            var r = SearchResult(id: "perf-\(index)", name: name,
                                 relativePath: "/共享/团队文档/2026/\(name)",
                                 sourceID: "nas_x", sourceName: "测试 NAS",
                                 kind: "file", size: 1024, localURL: nil, rank: 4)
            r.modifiedDate = now.addingTimeInterval(-86_400 * Double(index % 400))
            r.score = SearchRanking.score(name: name, path: r.relativePath, query: "季度报告",
                                          modified: r.modifiedDate, now: now).score
            return r
        }
        let started = Date()
        var window = SearchResultWindow()
        window.integrate(rows)
        let elapsed = Date().timeIntervalSince(started)
        print("[perf] 2000 行评分+合并+截断：\(String(format: "%.1f", elapsed * 1000)) ms")
        XCTAssertEqual(window.rows.count, 200)
        XCTAssertEqual(window.totalMatched, 2000)
        XCTAssertLessThan(elapsed, 1.0, "★ 2000 行超过 1 秒：一定是某处退化成了 O(n²) 或每行做了重活")
    }
}
