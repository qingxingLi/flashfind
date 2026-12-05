import XCTest
@testable import FlashFindCore

final class ToolRouterTests: XCTestCase {

    private let mac = "local_mac"
    private let work = "src_nas_work"

    private let gone = "src_nas_gone"

    private let finance = "src_nas_finance"

    private var facts: PermissionFacts {
        PermissionFacts(mcpEnabled: true,
                        allowedSources: [mac, work, gone],
                        existing: [mac, work, finance])
    }

    private var validFileID: String { "ff1_" + String(repeating: "a", count: 32) }

    func testUnknownToolIsReportedAsUnknownTool() {
        let result = ToolRouter.route(tool: "delete_file", arguments: [:], permission: facts)
        XCTAssertNil(result.request, "未知工具绝不能走到路由成功")
        XCTAssertEqual(result.failure?.code, "unknown_tool")
    }

    func testUnknownToolIsCheckedBeforeArguments() {
        let args: ToolArguments = ["query": .integer(42), "路径": .unsupported]
        XCTAssertEqual(ToolRouter.route(tool: "nope", arguments: args, permission: facts).failure?.code,
                       "unknown_tool")
    }

    func testEveryCatalogToolRoutesAndKeepsItsName() {
        for schema in ToolCatalog.all {
            let result = ToolRouter.route(tool: schema.name,
                                          arguments: ToolArguments(minimalArguments(for: schema.name)),
                                          permission: facts)
            guard let request = result.request else {
                XCTFail("\(schema.name) 路由失败：\(String(describing: result.failure))")
                continue
            }
            XCTAssertEqual(request.tool, schema.name)
        }
    }

    func testMissingQueryIsInvalidArgument() {
        let result = ToolRouter.route(tool: "locate", arguments: [:], permission: facts)
        XCTAssertEqual(result.failure?.code, "invalid_argument")
        XCTAssertEqual(result.failure?.argumentName, "query")
    }

    func testNonStringQueryIsInvalidArgument() {
        let result = ToolRouter.route(tool: "locate",
                                      arguments: ["query": .integer(2026)],
                                      permission: facts)
        XCTAssertEqual(result.failure?.code, "invalid_argument")
    }

    func testBlankQueryIsInvalidArgument() {
        for blank in ["", " ", "   ", "\n", "\t \n"] {
            let result = ToolRouter.route(tool: "locate",
                                          arguments: ["query": .string(blank)],
                                          permission: facts)
            XCTAssertEqual(result.failure?.code, "invalid_argument", "空白 query 被放过了：\(blank.debugDescription)")
        }
    }

    func testQueryIsTrimmedBeforeRouting() {
        let result = ToolRouter.route(tool: "search",
                                      arguments: ["query": .string("  季度报告 \n")],
                                      permission: facts)
        guard case .search(let query, _)? = result.request?.call else {
            return XCTFail("应当路由成 search：\(String(describing: result.failure))")
        }
        XCTAssertEqual(query, "季度报告")
    }

    func testNonIntegerLimitIsInvalidArgument() {
        let result = ToolRouter.route(tool: "locate",
                                      arguments: ["query": .string("报告"), "limit": .string("10")],
                                      permission: facts)
        XCTAssertEqual(result.failure?.code, "invalid_argument")
        XCTAssertEqual(result.failure?.argumentName, "limit")
    }

    func testNonPositiveLimitIsInvalidArgument() {
        for bad in [0, -1, -50] {
            let result = ToolRouter.route(tool: "locate",
                                          arguments: ["query": .string("报告"), "limit": .integer(bad)],
                                          permission: facts)
            XCTAssertEqual(result.failure?.code, "invalid_argument", "limit=\(bad) 被当成了默认值")
        }
    }

    func testLimitClampsAtSchemaMaximumAndReportsTruncation() {
        for tool in ["locate", "search", "recent"] {
            guard let schema = ToolCatalog.schema(named: tool),
                  let maximum = schema.parameter(named: "limit")?.maximum else {
                return XCTFail("\(tool) 没有 limit 上限")
            }
            let result = ToolRouter.route(tool: tool,
                                          arguments: ToolArguments(minimalArguments(for: tool)
                                                                   .merging(["limit": .integer(maximum + 1)]) { $1 }),
                                          permission: facts)
            guard result.request != nil else {
                return XCTFail("\(tool) 路由失败：\(String(describing: result.failure))")
            }
            XCTAssertEqual(limit(of: result)?.applied, maximum, "\(tool) 没钳到 schema 的上限")
            XCTAssertEqual(limit(of: result)?.wasClamped, true, "\(tool) 超上限却没报 wasClamped")
        }
    }

    func testOmittedLimitUsesTheRangeDefault() {
        let locate = ToolRouter.route(tool: "locate",
                                      arguments: ["query": .string("报告")],
                                      permission: facts)
        XCTAssertEqual(limit(of: locate),
                       LimitApplication(applied: LimitRange.locate.defaultValue, wasClamped: false))

        let many = ToolRouter.route(tool: "locate_many",
                                    arguments: ["queries": .stringArray(["a", "b"])],
                                    permission: facts)
        XCTAssertEqual(limit(of: many),
                       LimitApplication(applied: LimitRange.locateMany.defaultValue, wasClamped: false))
    }

    func testLimitParameterNameComesFromSchema() {
        let wrong = ToolRouter.route(tool: "locate_many",
                                     arguments: ["queries": .stringArray(["a"]), "limit": .integer(2)],
                                     permission: facts)
        XCTAssertEqual(wrong.failure?.code, "invalid_argument",
                       "locate_many 接受了 limit：说明参数名被写死了")
        XCTAssertEqual(wrong.failure?.argumentName, "limit")

        let right = ToolRouter.route(tool: "locate_many",
                                     arguments: ["queries": .stringArray(["a"]), "per_query_limit": .integer(2)],
                                     permission: facts)
        guard case .locateMany(_, let perQuery)? = right.request?.call else {
            return XCTFail("per_query_limit 没被识别：\(String(describing: right.failure))")
        }
        XCTAssertEqual(perQuery.applied, 2)
    }

    func testEveryRequiredParameterIsActuallyEnforced() {
        for schema in ToolCatalog.all {
            let result = ToolRouter.route(tool: schema.name, arguments: [:], permission: facts)
            if schema.requiredNames.isEmpty {
                XCTAssertNotNil(result.request,
                                "\(schema.name) 没有必填参数，空调用应当成功：\(String(describing: result.failure))")
            } else {
                XCTAssertEqual(result.failure?.code, "invalid_argument",
                               "\(schema.name) 的必填参数没被拦：\(schema.requiredNames)")
                XCTAssertTrue(schema.requiredNames.contains(result.failure?.argumentName ?? ""),
                              "\(schema.name) 报错的参数 \(result.failure?.argumentName ?? "-") 不在必填列表里")
            }
        }
    }

    func testKindAcceptsOnlyTheClosedSet() {
        for raw in ["file", "folder"] {
            let result = ToolRouter.route(tool: "locate",
                                          arguments: ["query": .string("报告"), "kind": .string(raw)],
                                          permission: facts)
            guard case .locate(_, let kind, _, _)? = result.request?.call else {
                return XCTFail("kind=\(raw) 路由失败：\(String(describing: result.failure))")
            }
            XCTAssertEqual(kind, FileKind(rawValue: raw))
        }
    }

    func testKindRejectsValuesOutsideTheClosedSet() {
        for bad in ["any", "pdf", "FILE", "Folder", "文件", ""] {
            let result = ToolRouter.route(tool: "locate",
                                          arguments: ["query": .string("报告"), "kind": .string(bad)],
                                          permission: facts)
            XCTAssertEqual(result.failure?.code, "invalid_argument", "kind=\(bad) 被放过了")
            XCTAssertEqual(result.failure?.argumentName, "kind")
        }
    }

    func testKindExposesExactlyFileAndFolderToAgents() throws {
        let schema = try XCTUnwrap(ToolCatalog.schema(named: "locate"))
        let declared = try XCTUnwrap(schema.parameter(named: "kind")?.allowedValues)
        XCTAssertEqual(declared, ["file", "folder"])
        XCTAssertEqual(declared, FileKind.allCases.map(\.rawValue))
    }

    func testOmittedSourceIDsSearchesEveryAuthorizedSource() {
        let result = ToolRouter.route(tool: "search",
                                      arguments: ["query": .string("报告")],
                                      permission: facts)
        XCTAssertEqual(result.request?.scope.sourceIDs, [mac, work])
        XCTAssertEqual(result.request?.scope.warnings, [])
    }

    func testEmptySourceIDsIsDeniedRatherThanOmitted() {
        let result = ToolRouter.route(tool: "search",
                                      arguments: ["query": .string("报告"), "source_ids": .stringArray([])],
                                      permission: facts)
        XCTAssertNil(result.request)
        XCTAssertEqual(result.failure?.code, "source_denied")
    }

    func testNullSourceIDsIsInvalidArgumentNotOmitted() {
        let result = ToolRouter.route(tool: "search",
                                      arguments: ["query": .string("报告"), "source_ids": .unsupported],
                                      permission: facts)
        XCTAssertNil(result.request, "null 被当成了「没传」，搜索范围被悄悄放大")
        XCTAssertEqual(result.failure?.code, "invalid_argument")
        XCTAssertEqual(result.failure?.argumentName, "source_ids")
    }

    func testSourceIDsRejectsBlankIdsAndNonStrings() {
        let blank = ToolRouter.route(tool: "search",
                                     arguments: ["query": .string("报告"), "source_ids": .stringArray([mac, "  "])],
                                     permission: facts)
        XCTAssertEqual(blank.failure?.code, "invalid_argument")

        let wrongType = ToolRouter.route(tool: "search",
                                         arguments: ["query": .string("报告"), "source_ids": .string(mac)],
                                         permission: facts)
        XCTAssertEqual(wrongType.failure?.code, "invalid_argument")
    }

    func testDuplicateSourceIDsDoNotDuplicateTheScope() {
        let result = ToolRouter.route(tool: "search",
                                      arguments: ["query": .string("报告"),
                                                   "source_ids": .stringArray([mac, mac, work])],
                                      permission: facts)
        XCTAssertEqual(result.request?.scope.sourceIDs, [mac, work])
    }

    func testPartiallyAuthorizedRequestRoutesWithWarnings() {
        let result = ToolRouter.route(tool: "search",
                                      arguments: ["query": .string("报告"),
                                                   "source_ids": .stringArray([mac, finance])],
                                      permission: facts)
        XCTAssertEqual(result.request?.scope.sourceIDs, [mac])
        XCTAssertEqual(result.request?.scope.warnings, ["source_denied:\(finance)"])
    }

    func testRequestedSourcesAllUnusableIsDenied() {
        let result = ToolRouter.route(tool: "search",
                                      arguments: ["query": .string("报告"),
                                                   "source_ids": .stringArray([finance, gone])],
                                      permission: facts)
        XCTAssertNil(result.request)
        XCTAssertEqual(result.failure?.code, "source_denied")
    }

    func testDeniedDecisionCannotProduceAScope() {
        XCTAssertNil(AuthorizationScope(granting: .deny(code: .sourceDenied, message: "no")))
        XCTAssertNil(AuthorizationScope(granting: .allow(sources: [], warnings: [])),
                     "空来源的 allow 也不许造出 scope")
        XCTAssertNotNil(AuthorizationScope(granting: .allow(sources: [mac], warnings: [])))
    }

    func testMasterSwitchOffDeniesEvenWithPerfectArguments() {
        let off = PermissionFacts(mcpEnabled: false, allowedSources: [mac], existing: [mac])
        let result = ToolRouter.route(tool: "locate",
                                      arguments: ["query": .string("报告")],
                                      permission: off)
        XCTAssertNil(result.request)
        XCTAssertEqual(result.failure?.code, "mcp_disabled")
    }

    func testPermissionIsRecomputedOnEveryCall() {
        let allowed = ToolRouter.route(tool: "locate",
                                       arguments: ["query": .string("报告")],
                                       permission: facts)
        XCTAssertNotNil(allowed.request)

        let revoked = PermissionFacts(mcpEnabled: true, allowedSources: [gone], existing: [mac, work])
        let denied = ToolRouter.route(tool: "locate",
                                      arguments: ["query": .string("报告")],
                                      permission: revoked)
        XCTAssertNil(denied.request)
        XCTAssertEqual(denied.failure?.code, "mcp_disabled")
    }

    func testListSourcesAlsoGoesThroughPermission() {
        let off = PermissionFacts(mcpEnabled: false, allowedSources: [mac], existing: [mac])
        XCTAssertEqual(ToolRouter.route(tool: "list_sources", arguments: [:], permission: off).failure?.code,
                       "mcp_disabled")

        let on = ToolRouter.route(tool: "list_sources", arguments: [:], permission: facts)
        XCTAssertEqual(on.request?.scope.sourceIDs, [mac, work])
        XCTAssertEqual(on.request?.tool, "list_sources")
    }

    func testListSourcesTakesNoArguments() {
        let result = ToolRouter.route(tool: "list_sources",
                                      arguments: ["limit": .integer(3)],
                                      permission: facts)
        XCTAssertEqual(result.failure?.code, "invalid_argument")
    }

    func testUnknownArgumentIsRejected() {
        let result = ToolRouter.route(tool: "locate",
                                      arguments: ["query": .string("报告"),
                                                   "path": .string("/Users/someone/secret.pdf")],
                                      permission: facts)
        XCTAssertEqual(result.failure?.code, "invalid_argument")
        XCTAssertEqual(result.failure?.argumentName, "path")
    }

    func testModifiedAfterParsesISO8601() throws {
        let result = ToolRouter.route(tool: "locate",
                                      arguments: ["query": .string("报告"),
                                                   "modified_after": .string("2026-10-01T00:00:00+08:00")],
                                      permission: facts)
        guard case .locate(_, _, let date, _)? = result.request?.call else {
            return XCTFail("modified_after 没解析：\(String(describing: result.failure))")
        }
        let utc = ISO8601DateFormatter()
        utc.timeZone = TimeZone(identifier: "UTC")
        XCTAssertEqual(utc.string(from: try XCTUnwrap(date)), "2026-09-30T16:00:00Z")
    }

    func testModifiedAfterRejectsGarbageAndDateOnly() {
        for bad in ["昨天", "2026-10-01", "2026/10/01 00:00", ""] {
            let result = ToolRouter.route(tool: "locate",
                                          arguments: ["query": .string("报告"),
                                                       "modified_after": .string(bad)],
                                          permission: facts)
            XCTAssertEqual(result.failure?.code, "invalid_argument", "modified_after=\(bad) 被放过")
        }
    }

    func testWithinDaysMustBeAPositiveInteger() {
        for bad in [0, -1] {
            let result = ToolRouter.route(tool: "recent",
                                          arguments: ["within_days": .integer(bad)],
                                          permission: facts)
            XCTAssertEqual(result.failure?.code, "invalid_argument", "within_days=\(bad) 被放过")
        }
        let ok = ToolRouter.route(tool: "recent",
                                  arguments: ["within_days": .integer(7)],
                                  permission: facts)
        guard case .recent(let days, _)? = ok.request?.call else {
            return XCTFail("within_days=7 路由失败：\(String(describing: ok.failure))")
        }
        XCTAssertEqual(days, 7)
    }

    func testQueriesRespectSchemaBounds() {
        let tooMany = ToolRouter.route(tool: "locate_many",
                                        arguments: ["queries": .stringArray(["1", "2", "3", "4", "5", "6"])],
                                        permission: facts)
        XCTAssertEqual(tooMany.failure?.code, "invalid_argument", "6 条查询被放过（schema 上限 5）")

        let empty = ToolRouter.route(tool: "locate_many",
                                      arguments: ["queries": .stringArray([])],
                                      permission: facts)
        XCTAssertEqual(empty.failure?.code, "invalid_argument", "空查询数组被放过")

        let five = ToolRouter.route(tool: "locate_many",
                                     arguments: ["queries": .stringArray(["1", "2", "3", "4", "5"])],
                                     permission: facts)
        XCTAssertNotNil(five.request)
    }

    func testQueriesRejectBlankEntries() {
        let result = ToolRouter.route(tool: "locate_many",
                                      arguments: ["queries": .stringArray(["报告", "   "])],
                                      permission: facts)
        XCTAssertEqual(result.failure?.code, "invalid_argument")
    }

    func testFileIDShapeIsEnforced() {
        let ok = ToolRouter.route(tool: "get_metadata",
                                  arguments: ["file_id": .string(validFileID)],
                                  permission: facts)
        guard case .getMetadata(let id)? = ok.request?.call else {
            return XCTFail("合法 file_id 被拒：\(String(describing: ok.failure))")
        }
        XCTAssertEqual(id.value, validFileID, "Router 应当把 file_id 原样交给 FileID")

        let bad = ["report.pdf",
                   "/Users/someone/secret.pdf",
                   "ff1_" + String(repeating: "a", count: 31),
                   "ff1_" + String(repeating: "A", count: 32),
                   "ff1_" + String(repeating: "z", count: 32),
                   "ff2_" + String(repeating: "a", count: 32)]
        for value in bad {
            let result = ToolRouter.route(tool: "get_metadata",
                                          arguments: ["file_id": .string(value)],
                                          permission: facts)
            XCTAssertEqual(result.failure?.code, "invalid_argument", "file_id=\(value) 被放过")
        }
    }

    func testRouterDoesNotImportMCP() throws {
        let code = codeOnly(try coreSource("ToolRouter.swift"))
        XCTAssertFalse(code.contains("import MCP"), "ToolRouter 不许 import MCP")
    }

    func testRouterHasNoSecondCopyOfLimitNumbers() throws {
        let code = codeOnly(try coreSource("ToolRouter.swift"))
        XCTAssertTrue(code.contains("LimitRange.forTool("),
                      "Router 没从 LimitRange 取上限：说明它自己抄了一份数字")
        XCTAssertFalse(code.contains("LimitRange(defaultValue:"),
                       "Router 自己构造了 LimitRange：上限又多了一份副本")
    }

    func testRouterDoesNotDecideAuthorizationByItself() throws {
        let code = codeOnly(try coreSource("ToolRouter.swift"))
        XCTAssertTrue(code.contains("PermissionPolicy.decision("),
                      "Router 没调用 PermissionPolicy")
        XCTAssertFalse(code.contains("allowedSources.contains"),
                       "Router 自己判了授权：会与 PermissionPolicy 的六步判定分叉")
    }

    func testRouterStaysAFreeFunctionLayer() throws {
        let code = codeOnly(try coreSource("ToolRouter.swift"))
        for banned in ["UserDefaults", "FileManager", "Keychain", "ClientPreferences",
                       "JSONRPC", "jsonrpc", "-32601", "MCP"] {
            XCTAssertFalse(code.contains(banned), "ToolRouter 里出现了 \(banned)")
        }
    }

    private func limit(of result: ToolRoutingResult) -> LimitApplication? {
        result.request?.call.limit
    }

    private func minimalArguments(for tool: String) -> [String: ToolArgument] {
        switch tool {
        case "list_sources":            return [:]
        case "locate", "search":        return ["query": .string("季度报告")]
        case "locate_many":             return ["queries": .stringArray(["季度报告", "预算表"])]
        case "get_metadata":            return ["file_id": .string(validFileID)]
        case "recent":                  return [:]
        default:                        return [:]
        }
    }

    private func coreSource(_ name: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("Sources/FlashFindCore/\(name)"),
                          encoding: .utf8)
    }

    private func codeOnly(_ source: String) -> String {
        source.split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> String in
                guard let range = line.range(of: "//") else { return String(line) }
                return String(line[line.startIndex..<range.lowerBound])
            }
            .joined(separator: "\n")
    }
}
