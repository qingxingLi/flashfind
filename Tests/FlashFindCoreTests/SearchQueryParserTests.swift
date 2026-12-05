import XCTest
@testable import FlashFindCore

final class SearchQueryParserTests: XCTestCase {

    private func parse(_ text: String) -> ParsedSearchQuery { SearchQueryParser.parse(text) }

    func testFormatWordAfterKeyword() {
        let q = parse("测试报告 ppt")
        XCTAssertEqual(q.terms, ["测试报告"])
        XCTAssertEqual(q.extensions, ["ppt", "pptx"])
        XCTAssertTrue(q.hasFormatFilter)
    }

    func testFormatWordBeforeKeyword() {
        let q = parse("ppt 测试报告")
        XCTAssertEqual(q.terms, ["测试报告"])
        XCTAssertEqual(q.extensions, ["ppt", "pptx"])
    }

    func testKeywordTextStripsFormatWords() {
        XCTAssertEqual(parse("2026 测试报告 pdf").keywords, "2026 测试报告")
        XCTAssertEqual(parse("月度 总结 xlsx").keywords, "月度 总结")
    }

    func testFamilyExpansionCoversBothGenerations() {
        XCTAssertEqual(parse("报告 ppt").extensions, ["ppt", "pptx"])
        XCTAssertEqual(parse("报告 doc").extensions, ["doc", "docx"])
        XCTAssertEqual(parse("报告 xls").extensions, ["xls", "xlsx"])
        XCTAssertEqual(parse("报告 jpg").extensions, ["jpg", "jpeg"])
    }

    func testRedundantFormatWordsDeduplicated() {
        XCTAssertEqual(parse("报告 doc docx").extensions, ["doc", "docx"])
    }

    func testDottedFormKeepsKeywordAndExtension() {
        let q = parse("测试报告.ppt")
        XCTAssertEqual(q.terms, ["测试报告"])
        XCTAssertEqual(q.extensions, ["ppt", "pptx"])
    }

    func testDottedWildcardDropsKeyword() {
        let q = parse("*.dwg")
        XCTAssertTrue(q.terms.isEmpty)
        XCTAssertEqual(q.extensions, ["dwg"])
    }

    func testDottedUnknownExtensionStillHonoredAsExplicitIntent() {
        let q = parse("报告.foo")
        XCTAssertEqual(q.terms, ["报告"])
        XCTAssertEqual(q.extensions, ["foo"])
    }

    func testCategoryWordExpandsToWholeClass() {
        let docs = parse("测试报告 文档").extensions
        XCTAssertTrue(docs.contains("doc") && docs.contains("docx") && docs.contains("pdf"))
        let images = parse("现场 图片").extensions
        XCTAssertTrue(images.contains("jpg") && images.contains("png"))
        let archives = parse("备份 压缩包").extensions
        XCTAssertTrue(archives.contains("zip") && archives.contains("rar"))
    }

    func testCategoryWordKeepsKeyword() {
        XCTAssertEqual(parse("测试报告 视频").keywords, "测试报告")
    }

    func testNumericSuffixStaysInKeyword() {
        let q = parse("2026.10 报告")
        XCTAssertEqual(q.terms, ["2026.10", "报告"])
        XCTAssertTrue(q.extensions.isEmpty)
        XCTAssertEqual(parse("v1.2").terms, ["v1.2"])
    }

    func testChineseAfterDotIsNotExtension() {
        XCTAssertEqual(parse("最终版.修改").terms, ["最终版.修改"])
    }

    func testGenericWordFileIsNotCategory() {
        let q = parse("文件 管理")
        XCTAssertEqual(q.terms, ["文件", "管理"])
        XCTAssertTrue(q.extensions.isEmpty)
    }

    func testUnknownWordStaysKeyword() {
        let q = parse("报告 abc")
        XCTAssertEqual(q.terms, ["报告", "abc"])
        XCTAssertTrue(q.extensions.isEmpty)
    }

    func testPlainKeywordQueryHasNoFormatFilter() {
        let q = parse("测试报告")
        XCTAssertEqual(q.extensions, [])
        XCTAssertFalse(q.hasFormatFilter)
    }

    func testEmptyInput() {
        XCTAssertTrue(parse("").isEmpty)
        XCTAssertTrue(parse("   ").isEmpty)
    }

    func testExplicitPrefix() {
        XCTAssertEqual(parse("报告 ext:ppt").extensions, ["ppt", "pptx"])
        XCTAssertEqual(parse("报告 ext:ppt").terms, ["报告"])
    }

    func testCaseInsensitive() {
        XCTAssertEqual(parse("报告 PPT").extensions, ["ppt", "pptx"])
        XCTAssertEqual(parse("报告 PDF").extensions, ["pdf"])
    }

    func testMultipleFormatWords() {
        XCTAssertEqual(parse("报告 ppt pdf").extensions, ["ppt", "pptx", "pdf"])
    }

    func testOnlyFormatWordLeavesKeywordEmpty() {
        let q = parse("ppt")
        XCTAssertTrue(q.terms.isEmpty)
        XCTAssertEqual(q.extensions, ["ppt", "pptx"])
        XCTAssertFalse(q.isEmpty)
    }

    func testZipIsExtensionNotCategory() {
        XCTAssertEqual(parse("备份 zip").extensions, ["zip"])
    }

    func testAmbiguousPPSStaysANameKeyword() {
        let q = parse("pps")
        XCTAssertEqual(q.terms, ["pps"], "裸写 pps 必须留作名字关键词")
        XCTAssertEqual(q.keywords, "pps")
        XCTAssertTrue(q.extensions.isEmpty, "裸写 pps 不该变成格式过滤")
        XCTAssertFalse(q.hasFormatFilter)
        XCTAssertTrue(q.matches("1.CL.017-PPS(黑色)原料-A2.pdf"),
                      "名字含 PPS 的 PDF 不能被格式过滤删掉")
        XCTAssertEqual(parse("PPS").terms, ["PPS"], "大写同样按名字关键词")
    }

    func testExplicitPPSAndOtherFormatWordsStillMeanFormat() {
        XCTAssertEqual(parse("ext:pps").extensions, ["pps", "ppsx"], "显式前缀仍按格式")
        XCTAssertEqual(parse("报告.pps").extensions, ["pps", "ppsx"], "带点写法仍是显式格式意图")
        XCTAssertEqual(parse("报告 ppt").extensions, ["ppt", "pptx"], "类型条用的 ppt 不受影响")
        XCTAssertEqual(parse("演示").extensions, ["ppt", "pptx", "pps", "ppsx", "key"])
        XCTAssertEqual(parse("pdf").extensions, ["pdf"], "普通格式词行为不变")
    }

    func testEveryFamilyKeyIsKnownExtension() {
        let known = FileFormatVocabulary.knownExtensions
        for (key, values) in FileFormatVocabulary.families {
            XCTAssertTrue(known.contains(key), "连带族的键 \(key) 必须在白名单里")
            for value in values { XCTAssertTrue(known.contains(value)) }
        }
    }

    func testCategoryValuesAreKnownExtensions() {
        let known = FileFormatVocabulary.knownExtensions
        for (word, values) in FileFormatVocabulary.categories {
            XCTAssertFalse(values.isEmpty, "类别词 \(word) 不能映射到空集合")
            for value in values { XCTAssertTrue(known.contains(value), "\(word) 的 \(value) 不在白名单") }
        }
    }

    func testMatchesHonorsFamily() {
        let q = parse("测试报告 ppt")
        XCTAssertTrue(q.matches("测试报告.ppt"))
        XCTAssertTrue(q.matches("测试报告.PPTX"))
        XCTAssertFalse(q.matches("测试报告.docx"))
        XCTAssertFalse(q.matches("测试报告"))
    }

    func testMatchesWithoutFormatFilterPassesEverything() {
        XCTAssertTrue(parse("测试报告").matches("随便什么.xyz"))
    }

    func testDotFileNameHasNoExtension() {
        XCTAssertEqual(ParsedSearchQuery.extensionOf(".gitignore"), "")
        XCTAssertEqual(ParsedSearchQuery.extensionOf("报告.PDF"), "pdf")
    }

    func testPlainFactoryKeepsWholeText() {
        let q = ParsedSearchQuery.plain("测试报告 ppt")
        XCTAssertEqual(q.terms, ["测试报告", "ppt"])
        XCTAssertTrue(q.extensions.isEmpty)
    }
}
