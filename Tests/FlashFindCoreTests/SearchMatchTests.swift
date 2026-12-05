import XCTest
@testable import FlashFindCore

final class SearchMatchTests: XCTestCase {

    private func grade(_ name: String, _ query: String, path: String = "") -> SearchMatchGrade {
        SearchMatch.evaluate(name: name, path: path, query: query).grade
    }

    private func value(_ name: String, _ query: String, path: String = "") -> Double {
        SearchMatch.evaluate(name: name, path: path, query: query).value
    }

    func testExactPrefixTermsKeepTheirOldGrades() {
        XCTAssertEqual(grade("report.pdf", "report.pdf"), .exact)
        XCTAssertEqual(grade("report-2026.pdf", "report"), .prefix)
        XCTAssertEqual(grade("annual report 2026.pdf", "report annual"), .terms)
        XCTAssertEqual(grade("scan001.pdf", "报告", path: "/共享/报告/scan001.pdf"), .pathOnly)
        XCTAssertEqual(grade("scan001.pdf", "完全不像"), .none)
    }

    func testLegacyRankMappingIsUnchanged() {
        XCTAssertEqual(SearchMatchGrade.exact.legacyRank, 0)
        XCTAssertEqual(SearchMatchGrade.prefix.legacyRank, 1)
        XCTAssertEqual(SearchMatchGrade.terms.legacyRank, 2)
        XCTAssertEqual(SearchMatchGrade.pathOnly.legacyRank, 3)
        XCTAssertEqual(SearchMatchGrade.subsequence.legacyRank, 4)
        XCTAssertEqual(SearchMatchGrade.partial.legacyRank, 4)
        XCTAssertEqual(SearchMatchGrade.typo.legacyRank, 4)
        XCTAssertEqual(SearchMatchGrade.none.legacyRank, 4)
    }

    func testSameNameIgnoresExtension() {
        XCTAssertEqual(grade("报告.pdf", "报告"), .exact)
        XCTAssertEqual(grade("报告", "报告"), .exact)
        XCTAssertEqual(grade("报告.txt", "报告"), .exact)
        XCTAssertEqual(SearchRanking.rank(name: "报告.pdf", path: "/共享/报告.pdf", query: "报告"), 0)
    }

    func testNameThatMerelyContainsTheQueryIsNotExact() {
        XCTAssertEqual(grade("年度报告.pdf", "报告"), .terms)
        XCTAssertEqual(grade("报告说明.pdf", "报告"), .prefix)
    }

    func testQueryIsNeverStrippedOfItsOwnDottedPart() {
        XCTAssertNotEqual(grade("report.pdf", "report.2026"), .exact,
                          "剥掉查询串的 `.2026` 会造出「搜 report.2026 命中 report.pdf」的假同名")
    }

    func testWordInitialAbbreviationMatches() {
        XCTAssertEqual(grade("best_seller_report.xlsx", "bsr"), .subsequence)
        let abbreviation = value("best_seller_report.xlsx", "bsr")
        XCTAssertGreaterThan(abbreviation, value("unrelated-file.pdf", "bsr"),
                             "缩写命中必须排在完全不像的文件前面")
    }

    func testLooseSubsequenceMatchesWithEnoughCompactness() {
        XCTAssertEqual(grade("abcdefghij.pdf", "ace"), .subsequence)
    }

    func testSubsequenceRejectsCharactersSpreadTooFarApart() {
        let spread = "a" + String(repeating: "x", count: 30) + "b"
            + String(repeating: "y", count: 30) + "c.pdf"
        XCTAssertEqual(grade(spread, "abc"), .none)
    }

    func testTwoCharacterQueryDoesNotFuzzyMatch() {
        XCTAssertEqual(grade("best_seller_report.xlsx", "bs"), .none)
    }

    func testMoreMatchedCharactersRankHigher() {
        let full = SearchMatch.evaluate(name: "项目说明报告.pdf", query: "项目报告")
        let threeOfFour = SearchMatch.evaluate(name: "项目汇报.pdf", query: "项目报告")

        XCTAssertEqual(full.grade, .subsequence, "四个字全中，按顺序但是不连续")
        XCTAssertEqual(threeOfFour.grade, .partial, "四个字中三个（命中率 0.75）")
        XCTAssertGreaterThan(full.value, threeOfFour.value)
    }

    func testSameCoveragePrefersTighterSpan() {
        let tight = SearchMatch.evaluate(name: "项目x报告.pdf", query: "项目报告")
        let loose = SearchMatch.evaluate(name: "项x目x报x告.pdf", query: "项目报告")
        XCTAssertEqual(tight.grade, .subsequence)
        XCTAssertEqual(loose.grade, .subsequence)
        XCTAssertGreaterThan(tight.value, loose.value)
    }

    func testPartialMatchRejectsLowCoverage() {

        XCTAssertEqual(grade("项目总结.pdf", "项目报告"), .none)

        XCTAssertEqual(grade("axbxcxd.pdf", "abcdefg"), .none)
    }

    func testSpreadOutFullMatchNeverDegradesToPartial() {
        let spread = "a" + String(repeating: "x", count: 30) + "b"
            + String(repeating: "y", count: 30) + "c.pdf"
        XCTAssertEqual(grade(spread, "abc"), .none)
    }

    func testTransposedCharactersLandInSubsequenceNotTypo() {
        XCTAssertEqual(grade("flashfind.pdf", "flshfind"), .subsequence,
                       "少一个字母仍然是有序子序列，不该走到编辑距离那一档")
    }

    func testTypoIsToleratedWithinDistance() {
        XCTAssertEqual(grade("flashfind.pdf", "flazhfind"), .typo)
        XCTAssertEqual(grade("quarterly.pdf", "quartxrly"), .typo)
    }

    func testShortQueryNeverGetsTypoTolerance() {
        XCTAssertEqual(grade("car.pdf", "cat"), .none)
    }

    func testDistantWordsAreNotTypos() {
        XCTAssertEqual(grade("flashfind.pdf", "flzzzfind"), .none)
    }

    func testChineseSubsequenceMatches() {
        XCTAssertEqual(grade("2026年度报告.pdf", "年报告"), .subsequence)
    }

    func testChineseTwoCharacterQueryStaysStrict() {
        XCTAssertEqual(grade("2026年度报告.pdf", "季度"), .none)
    }

    func testScoresAreMonotonicAcrossGrades() {
        let exact = value("report.pdf", "report.pdf")
        let prefix = value("report-2026.pdf", "report")
        let terms = value("2026 annual report.pdf", "annual report")
        let subsequence = value("best_seller_report.xlsx", "bsr")
        let partial = value("项目汇报.pdf", "项目报告")
        let typo = value("flashfind.pdf", "flazhfind")
        let pathOnly = value("scan001.pdf", "报告", path: "/共享/报告/scan001.pdf")
        let none = value("scan001.pdf", "完全不像")

        XCTAssertEqual(exact, 1.0, accuracy: 0.0001)
        XCTAssertGreaterThan(exact, prefix)
        XCTAssertGreaterThan(prefix, terms)
        XCTAssertGreaterThan(terms, subsequence)
        XCTAssertGreaterThan(subsequence, partial)
        XCTAssertGreaterThan(partial, typo)
        XCTAssertGreaterThan(typo, pathOnly)
        XCTAssertGreaterThan(pathOnly, none)
        XCTAssertEqual(none, 0, accuracy: 0.0001)

        XCTAssertGreaterThanOrEqual(subsequence, 0.60)
        XCTAssertLessThanOrEqual(subsequence, 0.745)
        XCTAssertGreaterThanOrEqual(partial, 0.46)
        XCTAssertLessThan(partial, 0.55)
        XCTAssertLessThanOrEqual(typo, 0.45)
    }

    func testEmptyQueryIsNoMatch() {
        XCTAssertEqual(SearchMatch.evaluate(name: "a.pdf", query: ""), .none)
        XCTAssertEqual(SearchMatch.evaluate(name: "a.pdf", query: "   "), .none)
    }

    func testCaseAndDiacriticsAreIgnored() {
        XCTAssertEqual(grade("Résumé.PDF", "resume"), .exact)
    }

    func testRankerStillReportsLegacyRank() {
        XCTAssertEqual(SearchRanking.rank(name: "report.pdf", path: "", query: "report.pdf"), 0)
        XCTAssertEqual(SearchRanking.rank(name: "report-2026.pdf", path: "", query: "report"), 1)
        XCTAssertEqual(SearchRanking.rank(name: "2026 annual report.pdf", path: "", query: "annual report"), 2)
        XCTAssertEqual(SearchRanking.rank(name: "scan001.pdf", path: "/共享/报告/scan001.pdf", query: "报告"), 3)

        XCTAssertEqual(SearchRanking.rank(name: "best_seller_report.xlsx", path: "", query: "bsr"), 4)
        XCTAssertEqual(SearchRanking.rank(name: "scan001.pdf", path: "", query: "完全不像"), 4)
    }
}
