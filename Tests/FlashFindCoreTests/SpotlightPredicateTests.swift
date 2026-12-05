import XCTest
@testable import FlashFindCore

final class SpotlightPredicateTests: XCTestCase {

    func testNothingToSearchReturnsNil() {
        XCTAssertNil(SpotlightPredicate.build(terms: [], extensions: [], includeContent: false))
    }

    func testNameOnlyNeverMentionsContent() throws {
        let predicate = try XCTUnwrap(SpotlightPredicate.build(terms: ["报告"], extensions: [],
                                                               includeContent: false))
        XCTAssertTrue(predicate.predicateFormat.contains("kMDItemFSName"))
        XCTAssertFalse(predicate.predicateFormat.contains("kMDItemTextContent"),
                       "开关关着就不能碰内容索引")
    }

    func testContentSearchIsAnOrWithTheNameClause() throws {
        let predicate = try XCTUnwrap(SpotlightPredicate.build(terms: ["报告"], extensions: [],
                                                               includeContent: true))
        let or = try XCTUnwrap(predicate as? NSCompoundPredicate)
        XCTAssertEqual(or.compoundPredicateType, .or)
        let format = predicate.predicateFormat
        XCTAssertTrue(format.contains("kMDItemFSName"))
        XCTAssertTrue(format.contains("kMDItemTextContent"))
    }

    func testExtensionStaysOutsideTheContentOr() throws {
        let predicate = try XCTUnwrap(SpotlightPredicate.build(terms: ["报告"], extensions: ["pdf"],
                                                               includeContent: true))
        let and = try XCTUnwrap(predicate as? NSCompoundPredicate)
        XCTAssertEqual(and.compoundPredicateType, .and, "顶层必须是 AND：格式对名字与内容同时生效")

        let children = and.subpredicates.compactMap { $0 as? NSPredicate }
        XCTAssertEqual(children.count, 2, "两半：一半是名字/内容的 OR，一半是格式")
        let or = try XCTUnwrap(children[0] as? NSCompoundPredicate)
        XCTAssertEqual(or.compoundPredicateType, .or)
        XCTAssertTrue(children[1].predicateFormat.contains(".pdf"), "格式那一半单独成句")
    }

    func testEveryTermIsRequiredOnBothSides() throws {
        let predicate = try XCTUnwrap(SpotlightPredicate.build(terms: ["报告", "2026"], extensions: [],
                                                               includeContent: true))
        let or = try XCTUnwrap(predicate as? NSCompoundPredicate)
        XCTAssertEqual(or.compoundPredicateType, .or)
        for side in or.subpredicates.compactMap({ $0 as? NSCompoundPredicate }) {
            XCTAssertEqual(side.compoundPredicateType, .and)
            XCTAssertEqual(side.subpredicates.count, 2, "两个词 → 两条 LIKE，必须 AND 起来")
        }
    }

    func testWildcardsAreEscaped() {
        XCTAssertEqual(SpotlightPredicate.escaped("a*b"), "a\\*b")
        XCTAssertEqual(SpotlightPredicate.escaped("a?b"), "a\\?b")
        XCTAssertEqual(SpotlightPredicate.escaped("a\\b"), "a\\\\b")
    }
}
