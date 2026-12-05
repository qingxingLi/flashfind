import XCTest
@testable import FlashFindCore

final class ToolSchemaTests: XCTestCase {


    func testCatalogIsExactlyTheSixApprovedTools() {
        XCTAssertEqual(ToolCatalog.all.map(\.name),
                       ["list_sources", "locate", "locate_many", "search", "get_metadata", "recent"])
        XCTAssertEqual(Set(ToolCatalog.all.map(\.name)).count, 6, "有重名")
    }

    func testNoMutatingOrReadingToolsInThisVersion() {
        let forbidden = ["write", "delete", "remove", "move", "rename", "open", "reveal", "read"]
        for tool in ToolCatalog.all {
            for word in forbidden {
                XCTAssertFalse(tool.name.lowercased().contains(word),
                               "1.1.2 不该出现 \(tool.name)（含 \(word)）")
            }
        }
    }

    func testEveryToolHasAnEnglishNonEmptySummary() {
        for tool in ToolCatalog.all {
            XCTAssertFalse(tool.summary.isEmpty, "\(tool.name) 没有描述，Agent 不会知道什么时候用它")
            XCTAssertGreaterThan(tool.summary.count, 30, "\(tool.name) 的描述太短，无法区分它与相邻工具")
            let isASCII = tool.summary.unicodeScalars.allSatisfy { $0.isASCII }
            XCTAssertTrue(isASCII, "\(tool.name) 的 description 混进了非 ASCII 字符：它会进 Agent 上下文")
        }
    }


    func testListSourcesTakesNoParameters() {
        let schema = try! XCTUnwrap(ToolCatalog.schema(named: "list_sources"))
        XCTAssertTrue(schema.parameters.isEmpty,
                      "list_sources 不吃参数：它的语义是「我可以用哪些来源」，不是「筛来源」")
    }

    func testLocateParameterShape() {
        let schema = try! XCTUnwrap(ToolCatalog.schema(named: "locate"))
        XCTAssertEqual(schema.parameters.map(\.name), ["query", "source_ids", "kind", "modified_after", "limit"])
        XCTAssertEqual(schema.requiredNames, ["query"])

        let kind = try! XCTUnwrap(schema.parameter(named: "kind"))
        XCTAssertEqual(kind.allowedValues, ["file", "folder"], "kind 在 1.1.2 只有这两种取值")

        let limit = try! XCTUnwrap(schema.parameter(named: "limit"))
        XCTAssertFalse(limit.isRequired)
        XCTAssertEqual(limit.defaultValue, .integer(5))
        XCTAssertEqual(limit.maximum, 20)
    }

    func testLocateManyParameterShape() {
        let schema = try! XCTUnwrap(ToolCatalog.schema(named: "locate_many"))
        XCTAssertEqual(schema.parameters.map(\.name), ["queries", "per_query_limit", "source_ids"])
        XCTAssertEqual(schema.requiredNames, ["queries"])

        let queries = try! XCTUnwrap(schema.parameter(named: "queries"))
        XCTAssertEqual(queries.kind, .stringArray)
        XCTAssertEqual(queries.minItems, 1)
        XCTAssertEqual(queries.maxItems, 5, "一次最多 5 个查询：再多应该由 Agent 拆成两次调用")

        let perQuery = try! XCTUnwrap(schema.parameter(named: "per_query_limit"))
        XCTAssertEqual(perQuery.defaultValue, .integer(3))
        XCTAssertEqual(perQuery.maximum, 5)
    }

    func testSearchIsWiderThanLocate() {
        let search = try! XCTUnwrap(ToolCatalog.schema(named: "search"))
        let locate = try! XCTUnwrap(ToolCatalog.schema(named: "locate"))
        let searchLimit = try! XCTUnwrap(search.parameter(named: "limit"))
        let locateLimit = try! XCTUnwrap(locate.parameter(named: "limit"))

        XCTAssertEqual(searchLimit.defaultValue, .integer(10))
        XCTAssertEqual(searchLimit.maximum, 50)
        XCTAssertGreaterThan(searchLimit.maximum!, locateLimit.maximum!,
                             "search 是宽口径：上限必须大于 locate，否则两个工具没有区别")
    }

    func testRecentParameterShape() {
        let schema = try! XCTUnwrap(ToolCatalog.schema(named: "recent"))
        XCTAssertEqual(schema.parameters.map(\.name), ["limit", "source_ids", "within_days"])
        XCTAssertTrue(schema.requiredNames.isEmpty)

        let withinDays = try! XCTUnwrap(schema.parameter(named: "within_days"))
        XCTAssertEqual(withinDays.kind, .integer)
        XCTAssertEqual(withinDays.minimum, 1, "0 天没有意义，应判 invalid 而不是「搜今天」")
    }

    func testGetMetadataTakesFileIDOnly() {
        let schema = try! XCTUnwrap(ToolCatalog.schema(named: "get_metadata"))
        XCTAssertEqual(schema.parameters.map(\.name), ["file_id"])
        XCTAssertEqual(schema.requiredNames, ["file_id"])
    }

    func testNoToolAcceptsAPathAsInput() {
        for tool in ToolCatalog.all {
            for parameter in tool.parameters {
                let name = parameter.name.lowercased()
                XCTAssertFalse(name.contains("path") || name.contains("filepath") || name.contains("directory"),
                               "\(tool.name) 接受路径参数 \(parameter.name)：身份必须走 file_id")
            }
        }
    }

    func testParameterNamesAreUniqueWithinEachTool() {
        for tool in ToolCatalog.all {
            let names = tool.parameters.map(\.name)
            XCTAssertEqual(names.count, Set(names).count, "\(tool.name) 的参数重名")
        }
    }


    func testEachToolClampsToItsOwnMaximum() {
        XCTAssertEqual(LimitRange.forTool("locate")?.maximum, 20)
        XCTAssertEqual(LimitRange.forTool("search")?.maximum, 50)
        XCTAssertEqual(LimitRange.forTool("recent")?.maximum, 20)
        XCTAssertEqual(LimitRange.forTool("locate_many")?.maximum, 5)
        XCTAssertNil(LimitRange.forTool("list_sources"), "无 limit 的工具不该有一个「顺手给」的默认上限")
        XCTAssertNil(LimitRange.forTool("get_metadata"))
    }

    func testLimitDefaultsWhenOmitted() {
        let range = try! XCTUnwrap(LimitRange.forTool("locate"))
        XCTAssertEqual(range.apply(nil), .applied(.init(applied: 5, wasClamped: false)))
    }

    func testLimitClampsAndReportsTruncation() {
        let range = try! XCTUnwrap(LimitRange.forTool("locate"))
        XCTAssertEqual(range.apply(3), .applied(.init(applied: 3, wasClamped: false)))
        XCTAssertEqual(range.apply(20), .applied(.init(applied: 20, wasClamped: false)))
        XCTAssertEqual(range.apply(1000), .applied(.init(applied: 20, wasClamped: true)),
                       "超上限要钳位并告诉 Agent 被截断了，不能静默返回 20 条当没事")
    }

    func testNonPositiveLimitIsInvalidNotDefaulted() {
        let range = try! XCTUnwrap(LimitRange.forTool("search"))
        XCTAssertEqual(range.apply(0), .invalid)
        XCTAssertEqual(range.apply(-1), .invalid)
    }


    func testUnknownToolHasNoSchema() {
        XCTAssertNil(ToolCatalog.schema(named: "open_file"))
        XCTAssertNil(ToolCatalog.schema(named: ""))
        XCTAssertNil(ToolCatalog.schema(named: "LOCATE"), "工具名大小写敏感，不做模糊匹配")
    }

    func testLookupFindsEveryToolInTheCatalog() {
        for tool in ToolCatalog.all {
            XCTAssertEqual(ToolCatalog.schema(named: tool.name), tool)
        }
    }

    func testDescriptionsExplainKeywordsContentScopeAndZeroScore() {
        let locate = try! XCTUnwrap(ToolCatalog.schema(named: "locate"))
        XCTAssertTrue(locate.summary.contains("keywords"))
        XCTAssertTrue(locate.summary.contains("file contents are never read"))
        XCTAssertTrue(locate.summary.contains("score of 0"))
        let query = try! XCTUnwrap(locate.parameter(named: "query"))
        XCTAssertTrue(query.summary.contains("Do not pass a full descriptive sentence"))

        let search = try! XCTUnwrap(ToolCatalog.schema(named: "search"))
        XCTAssertTrue(search.summary.contains("Use it FIRST"),
                      "描述性查询要先走 search，不能让 locate 独自扛")

        let list = try! XCTUnwrap(ToolCatalog.schema(named: "list_sources"))
        XCTAssertTrue(list.summary.contains("has_provider"))
        XCTAssertTrue(list.summary.contains("path_root_kind"))
        XCTAssertTrue(list.summary.contains("NOT a connectivity check"),
                      "装配状态不许被写成健康度")
        XCTAssertTrue(list.summary.contains("Never fall back to scanning the filesystem"))
    }
}
