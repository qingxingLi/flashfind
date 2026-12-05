import XCTest
@testable import FlashFindCore

final class LocateResponseTests: XCTestCase {

    private func makeResult(name: String = "年度汇总报告.xlsx",
                            path: String = "供应商资料/年度汇总报告.xlsx",
                            sourceID: String = "src_nas_work",
                            kind: FileKind = .file,
                            score: Double = 0.87,
                            reasons: [LocateReason] = [.nameMatch, .recentlyModified]) throws -> LocateResult {
        try LocateResult(fileID: FileID.make(sourceID: sourceID, canonicalRelativePath: path),
                         name: name,
                         relativePath: path,
                         sourceID: sourceID,
                         kind: kind,
                         score: score,
                         reasons: reasons)
    }

    private func application(_ applied: Int = LimitRange.locate.defaultValue,
                             wasClamped: Bool = false) -> LimitApplication {
        LimitApplication(applied: applied, wasClamped: wasClamped)
    }

    private func makeResponse(_ candidates: [LocateResult],
                              limit: Int = LimitRange.locate.defaultValue,
                              wasClamped: Bool = false,
                              warnings: [String] = []) -> LocateResponse {
        LocateResponse(selecting: candidates,
                       application: application(limit, wasClamped: wasClamped),
                       warnings: warnings)
    }

    func testTheSuccessPayloadHasExactlyTheFrozenTopLevelKeys() throws {
        let response = makeResponse([try makeResult()])
        guard case .object(let fields) = response.payload() else {
            return XCTFail("结果必须是 JSON 对象")
        }
        XCTAssertEqual(Set(fields.keys),
                       ["results", "truncated", "limit_applied", "warnings"],
                       "顶层字段被改了：改它就要改这条用例，并且要在方案里写明理由")
    }

    func testEveryHitCarriesExactlyTheFrozenKeys() throws {
        let response = makeResponse([try makeResult()])
        guard case .object(let fields) = response.payload(),
              case .array(let items)? = fields["results"],
              case .object(let hit)? = items.first else {
            return XCTFail("结果结构不对")
        }
        XCTAssertEqual(Set(hit.keys),
                       ["file_id", "name", "relative_path", "source_id", "kind", "score", "reasons"],
                       "单条结果的字段被改了")
    }

    func testRetiredFieldsDoNotComeBack() throws {
        let response = makeResponse([try makeResult()])
        guard case .object(let fields) = response.payload(),
              case .array(let items)? = fields["results"],
              case .object(let hit)? = items.first else {
            return XCTFail("结果结构不对")
        }
        for retired in ["path", "absolute_path", "full_path", "source", "source_name",
                        "size", "modified", "modified_at", "ranking_score",
                        "history_match", "changed_since_last_access", "id"] {
            XCTAssertNil(hit[retired], "字段「\(retired)」又回来了：1.1.2 的 locate 只给最小集")
        }
    }

    func testTheHitValuesAreCarriedVerbatim() throws {
        let id = try FileID.make(sourceID: "src_nas_work",
                                 canonicalRelativePath: "供应商资料/年度汇总报告.xlsx")
        let response = makeResponse([try makeResult()])
        guard case .object(let fields) = response.payload(),
              case .array(let items)? = fields["results"],
              case .object(let hit)? = items.first else {
            return XCTFail("结果结构不对")
        }
        XCTAssertEqual(hit["file_id"], .string(id.value))
        XCTAssertEqual(hit["name"], .string("年度汇总报告.xlsx"))
        XCTAssertEqual(hit["relative_path"], .string("供应商资料/年度汇总报告.xlsx"))
        XCTAssertEqual(hit["source_id"], .string("src_nas_work"))
        XCTAssertEqual(hit["kind"], .string("file"))
        XCTAssertEqual(hit["score"], .double(0.87))
        XCTAssertEqual(hit["reasons"], .array([.string("name-match"), .string("recently-modified")]))
    }

    func testTheResultOrderIsPreserved() throws {
        let first = try makeResult(name: "zeta", path: "docs/zeta.txt", score: 0.9)
        let second = try makeResult(name: "alpha", path: "docs/alpha.txt", score: 0.5)
        let third = try makeResult(name: "mu", path: "docs/mu.txt", score: 0.1)
        let response = makeResponse([first, second, third])
        guard case .object(let fields) = response.payload(),
              case .array(let items)? = fields["results"] else {
            return XCTFail("结果结构不对")
        }
        let names = items.compactMap { item -> String? in
            guard case .object(let hit) = item, case .string(let name)? = hit["name"] else { return nil }
            return name
        }
        XCTAssertEqual(names, ["zeta", "alpha", "mu"], "结果顺序被重排了")
    }

    func testReasonsOnlyComeFromTheClosedSet() {
        XCTAssertEqual(LocateReason.allCases.map(\.rawValue).sorted(),
                       ["located-recently", "metadata-access", "name-match", "recently-modified"],
                       "reasons 是闭集（§7.1）：加一个值要同时改权重表与这条用例")
    }

    func testAnEmptyResultListIsStillASuccessPayload() throws {
        let response = makeResponse([])
        guard case .object(let fields) = response.payload() else { return XCTFail() }
        XCTAssertEqual(fields["results"], .array([]))
        XCTAssertEqual(fields["truncated"], .bool(false))
        XCTAssertEqual(fields["limit_applied"], .int(5))
        XCTAssertEqual(fields["warnings"], .array([]))
    }

    func testThreeHitsUnderTheLimitAreNotTruncated() throws {
        let response = makeResponse(try (0..<3).map { _ in try makeResult() }, limit: 20)
        XCTAssertFalse(response.truncated, "3 条候选、上限 20：没有更多结果，不能说 truncated")
        XCTAssertEqual(response.limitApplied, 20)
        XCTAssertEqual(response.results.count, 3)
    }

    func testExactlyTheLimitIsNotTruncated() throws {
        let response = makeResponse(try (0..<20).map { _ in try makeResult() }, limit: 20)
        XCTAssertFalse(response.truncated, "候选正好 20 条、上限 20：没有第 21 条就不能说还有更多")
        XCTAssertEqual(response.results.count, 20)
    }

    func testHavingOneMoreCandidateThanTheLimitIsTruncated() throws {
        let response = makeResponse(try (0..<21).map { _ in try makeResult() }, limit: 20)
        XCTAssertTrue(response.truncated)
        XCTAssertEqual(response.results.count, 20, "只回前 limit_applied 条")
    }

    func testAClampedLimitIsNotATruncatedResult() throws {
        let response = makeResponse(try (0..<3).map { _ in try makeResult() },
                                    limit: 20, wasClamped: true)
        XCTAssertFalse(response.truncated, "参数被钳位不等于还有更多结果")
        XCTAssertEqual(response.limitApplied, 20, "生效条数仍然是上限")
        XCTAssertEqual(response.results.count, 3)
    }

    func testWarningsAreCarriedVerbatim() throws {
        let warnings = ["source_denied:src_nas_gone"]
        let response = makeResponse([try makeResult()], warnings: warnings)
        guard case .object(let fields) = response.payload() else { return XCTFail() }
        XCTAssertEqual(fields["warnings"], .array([.string("source_denied:src_nas_gone")]))
        XCTAssertEqual(fields["truncated"], .bool(false), "来源失败不是「还有更多结果」")
    }

    func testAnAbsolutePathCannotBecomeAResult() throws {
        let id = try FileID.make(sourceID: "local_mac", canonicalRelativePath: "docs/a.txt")
        XCTAssertThrowsError(try LocateResult(fileID: id,
                                              name: "a.txt",
                                              relativePath: "/Users/someone/docs/a.txt",
                                              sourceID: "local_mac",
                                              kind: .file,
                                              score: 0.5,
                                              reasons: [])) { error in
            XCTAssertEqual(error as? LocateResult.Error, .unsafePath)
        }
    }

    func testAScoreOutsideZeroToOneCannotBecomeAResult() throws {
        let id = try FileID.make(sourceID: "local_mac", canonicalRelativePath: "docs/a.txt")
        for bad in [-0.1, 1.1, 87.0, Double.nan, Double.infinity] {
            XCTAssertThrowsError(try LocateResult(fileID: id, name: "a.txt",
                                                  relativePath: "docs/a.txt",
                                                  sourceID: "local_mac",
                                                  kind: .file, score: bad, reasons: []),
                                 "越界分数被接受：\(bad)") { error in
                XCTAssertEqual(error as? LocateResult.Error, .scoreOutOfRange)
            }
        }
    }

    func testTheJSONIsOneParsableObject() throws {
        let response = makeResponse([try makeResult()])
        let json = try response.json()
        let decoded = try JSONSerialization.jsonObject(with: Data(json.utf8))
        let fields = try XCTUnwrap(decoded as? [String: Any])
        XCTAssertEqual(fields["limit_applied"] as? Int, 5)
        XCTAssertEqual(fields["truncated"] as? Bool, false)
        let results = try XCTUnwrap(fields["results"] as? [[String: Any]])
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results[0]["kind"] as? String, "file")
        XCTAssertEqual(results[0]["score"] as? Double, 0.87)
        XCTAssertFalse(json.contains("\n"), "结果 JSON 必须是单行（报文按行切帧）")
    }

    func testTheSameResponseSerialisesIdenticallyTwice() throws {
        let response = makeResponse((0..<21).map { _ in try! makeResult() },
                                     limit: 20,
                                     warnings: ["source_denied:src_nas_gone"])
        XCTAssertEqual(try response.json(), try response.json())
    }
}
