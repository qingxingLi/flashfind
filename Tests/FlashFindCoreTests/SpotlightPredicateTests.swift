import XCTest
@testable import FlashFindCore

/// Spotlight 谓词的形状。
///
/// 为什么值得单测：内容搜索是**一个 OR 分支**，而格式限制必须留在 OR 外面继续
/// AND。括号错成 `名字 OR (内容 AND 格式)` 时，界面上只表现为「偶尔多几条
/// 名字命中但格式不符的行」，肉眼几乎查不出来。所以这里断言的是**结构**
/// （`NSCompoundPredicate` 的层级），不是拼出来的字符串。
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

    /// 格式限制必须在 OR **外面**：`(名字 OR 内容) AND 格式`。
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

    /// 多词在内容侧也要全命中，口径与名字侧一致。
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

    /// `LIKE` 的 `*` `?` `\` 是通配符：字面量必须转义，否则搜 `100%`、`a*b`
    /// 会变成一条匹配一切的模式。
    func testWildcardsAreEscaped() {
        XCTAssertEqual(SpotlightPredicate.escaped("a*b"), "a\\*b")
        XCTAssertEqual(SpotlightPredicate.escaped("a?b"), "a\\?b")
        XCTAssertEqual(SpotlightPredicate.escaped("a\\b"), "a\\\\b")
    }
}
