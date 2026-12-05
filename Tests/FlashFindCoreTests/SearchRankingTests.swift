import XCTest
@testable import FlashFindCore

final class SearchRankingTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_793_000_000)


    func testRecencyIsOneForJustModified() {
        XCTAssertEqual(SearchRanking.recency(modified: now, now: now), 1, accuracy: 1e-9)
    }

    func testRecencyHalvesAtHalfLife() {
        let halfLifeAgo = now.addingTimeInterval(-SearchRanking.recencyHalfLife)
        XCTAssertEqual(SearchRanking.recency(modified: halfLifeAgo, now: now), 0.5, accuracy: 1e-9)
    }

    func testUndatedResultGetsTheNeutralRecency() {
        XCTAssertEqual(SearchRanking.recency(modified: nil, now: now),
                       SearchRanking.undatedRecency, accuracy: 1e-9)
        XCTAssertGreaterThan(SearchRanking.undatedRecency, 0)
        XCTAssertLessThan(SearchRanking.undatedRecency, 0.5)
    }

    func testFutureTimestampIsClampedToOne() {
        let future = now.addingTimeInterval(86_400 * 30)
        XCTAssertEqual(SearchRanking.recency(modified: future, now: now), 1, accuracy: 1e-9)
    }

    func testVeryOldFileApproachesZero() {
        let decadeAgo = now.addingTimeInterval(-86_400 * 3650)
        XCTAssertLessThan(SearchRanking.recency(modified: decadeAgo, now: now), 0.001)
    }


    func testWeightsSumToOneAndScoreStaysInRange() {
        XCTAssertEqual(SearchRanking.matchWeight + SearchRanking.recencyWeight, 1.0, accuracy: 1e-9)
        XCTAssertEqual(SearchRanking.score(match: 1, modified: now, now: now), 1.0, accuracy: 1e-9)
        XCTAssertEqual(SearchRanking.score(match: 0, modified: nil, now: now),
                       SearchRanking.recencyWeight * SearchRanking.undatedRecency, accuracy: 1e-9)
    }

    func testOutOfRangeMatchValueIsClamped() {
        XCTAssertEqual(SearchRanking.score(match: 2.5, modified: now, now: now), 1.0, accuracy: 1e-9)
        XCTAssertEqual(SearchRanking.score(match: -3, modified: now, now: now),
                       SearchRanking.recencyWeight, accuracy: 1e-9)
    }

    func testMatchQualityOutweighsRecencyWithinReasonableRanges() {
        let decadeOld = now.addingTimeInterval(-86_400 * 3650)
        let exactButOld = SearchRanking.score(match: 1.0, modified: decadeOld, now: now)
        let weakButFresh = SearchRanking.score(match: 0.40, modified: now, now: now)
        XCTAssertGreaterThan(exactButOld, weakButFresh,
                             "「只沾边但很新」不能压过「整名命中但很老」")
    }

    func testSameMatchQualityPrefersNewerFile() {
        let fresh = SearchRanking.score(match: 0.76, modified: now, now: now)
        let old = SearchRanking.score(match: 0.76, modified: now.addingTimeInterval(-86_400 * 400), now: now)
        XCTAssertGreaterThan(fresh, old)
    }

    func testConvenienceEntryMatchesTheSeparateCalls() {
        let combined = SearchRanking.score(name: "报告.pdf", path: "/共享/报告.pdf",
                                           query: "报告", modified: now, now: now)
        XCTAssertEqual(combined.rank, 0)
        XCTAssertEqual(combined.match, .exact)
        XCTAssertEqual(combined.score,
                       SearchRanking.score(match: SearchMatch.evaluate(name: "报告.pdf",
                                                                       path: "/共享/报告.pdf",
                                                                       query: "报告").value,
                                           modified: now, now: now),
                       accuracy: 1e-9)
    }


    func testUserPriorityLadderAtTheSameTimestamp() {
        let query = "报告"
        let names = ["报告.pdf", "报告说明.pdf", "测试报告.pdf", "扫描件.pdf"]
        let ordered = names
            .map { ($0, SearchRanking.score(name: $0, path: "/共享/" + $0, query: query,
                                            modified: now, now: now).score) }
            .sorted { $0.1 > $1.1 }
            .map(\.0)
        XCTAssertEqual(ordered, names, "同名 > 前缀 > 含词 > 不像")
    }

    func testWithinTheTopTierTheNewerFileWins() {
        let fresh = SearchRanking.score(name: "报告.pdf", query: "报告", modified: now, now: now)
        let old = SearchRanking.score(name: "报告.docx", query: "报告",
                                      modified: now.addingTimeInterval(-86_400 * 400), now: now)
        XCTAssertEqual(fresh.match, .exact)
        XCTAssertEqual(old.match, .exact)
        XCTAssertGreaterThan(fresh.score, old.score)
    }

    func testRecencyCanOutweighTheGapBetweenAdjacentTiers() {
        let decadeOld = now.addingTimeInterval(-86_400 * 3650)
        let exactButOld = SearchRanking.score(name: "报告.pdf", query: "报告",
                                              modified: decadeOld, now: now)
        let prefixButFresh = SearchRanking.score(name: "报告说明.pdf", query: "报告",
                                                 modified: now, now: now)
        XCTAssertGreaterThan(prefixButFresh.score, exactButOld.score,
                             "按现行 0.72/0.28，时间确实能把相邻两层翻过来")
    }
}
