import XCTest
@testable import FlashFindCore

final class SearchResultFilterTests: XCTestCase {

    private func row(_ name: String,
                     kind: String = "file",
                     sourceID: String? = "src1",
                     path: String = "/Book/\(UUID().uuidString)") -> SearchResult {
        var result = SearchResult(id: name + path, name: name, relativePath: path,
                                  sourceID: sourceID, sourceName: "测试来源",
                                  kind: kind, size: 1, localURL: nil)
        result.fileType = kind == "directory" ? "folder" : "file"
        return result
    }

    private var pdf: SearchFileTypeCatalog.FileType {
        SearchFileTypeCatalog.all.first { $0.id == "type:pdf" }!
    }
    private var photo: SearchFileTypeCatalog.FileType {
        SearchFileTypeCatalog.all.first { $0.id == "type:photo" }!
    }

    func testNoTypeFilterPassesEverything() {
        XCTAssertTrue(SearchResultFilter.matches(fileType: nil, name: "报告.pdf", kind: "file"))
        XCTAssertTrue(SearchResultFilter.matches(fileType: nil, name: "项目", kind: "directory"))
    }

    func testTypeFilterKeepsOnlyThatFamily() {
        XCTAssertTrue(SearchResultFilter.matches(fileType: pdf, name: "报告.pdf", kind: "file"))
        XCTAssertFalse(SearchResultFilter.matches(fileType: pdf, name: "报告.docx", kind: "file"))
        XCTAssertTrue(SearchResultFilter.matches(fileType: photo, name: "海边.jpg", kind: "file"),
                      "「照片」是类别词，要走 FileFormatVocabulary 展开成整类")
    }

    func testTypeFilterDropsFolders() {
        XCTAssertFalse(SearchResultFilter.matches(fileType: pdf, name: "项目资料", kind: "directory"))
    }

    func testUnrestrictedLocationKeepsEverything() {
        XCTAssertTrue(SearchResultFilter.matches(location: .unrestricted, result: row("a.pdf")))
        XCTAssertTrue(SearchResultFilter.matches(location: .unrestricted, result: row("b", sourceID: nil)))
    }

    func testLocalLocationOnlyKeepsLocalRows() {
        XCTAssertTrue(SearchResultFilter.matches(location: .local, result: row("a.pdf", sourceID: nil)))
        XCTAssertFalse(SearchResultFilter.matches(location: .local, result: row("a.pdf", sourceID: "src1")))
    }

    func testLocalLocationAcceptsSpotlightAndAppRows() {
        XCTAssertTrue(SearchResultFilter.matches(location: .local,
                                                 result: row("a.pdf", sourceID: SearchSource.local.id)),
                      "Spotlight（本机主搜索路径）的结果必须算「此 Mac」")
        XCTAssertTrue(SearchResultFilter.matches(location: .local,
                                                 result: row("Xcode.app", sourceID: SearchSource.apps.id)),
                      "应用搜索同属 .local 一侧")
        XCTAssertFalse(SearchResultFilter.matches(location: .local,
                                                  result: row("a.pdf", sourceID: "nas-fixture")))
    }

    func testLocalSourcePredicateCoversAllThreeIdentifiers() {
        XCTAssertTrue(SearchSource.isLocalResultSource(nil))
        XCTAssertTrue(SearchSource.isLocalResultSource("local_mac"))
        XCTAssertTrue(SearchSource.isLocalResultSource("local_apps"))
        XCTAssertFalse(SearchSource.isLocalResultSource("nas-fixture"))
        XCTAssertFalse(SearchSource.isLocalResultSource(""), "空串不是「没来源」，别让它冒充本机")
    }

    func testLocalRootTargetAcceptsNilAndSpotlightRows() {
        let target = SearchTarget.sourceRoot(sourceID: SearchSource.local.id, root: "/")
        XCTAssertTrue(SearchResultFilter.matches(location: target,
                                                 result: row("a.pdf", sourceID: nil, path: "/Users/x/a.pdf")),
                      "本机文件夹遍历的行没有 sourceID，仍属「此 Mac」")
        XCTAssertTrue(SearchResultFilter.matches(location: target,
                                                 result: row("b.log", sourceID: "local_mac", path: "/Users/x/b.log")))
        XCTAssertFalse(SearchResultFilter.matches(location: target,
                                                  result: row("c.pdf", sourceID: "nas-fixture", path: "/Book/c.pdf")),
                       "NAS 的行不能因为「本机判据放宽」也被收进来")
    }

    func testPinningALocalBatchKeepsEverySpotlightRow() {
        let spotlightRows = (0..<59).map {
            row("测试-\($0).log", sourceID: SearchSource.local.id, path: "/Users/x/Documents/测试-\($0).log")
        }
        let pinned = PinnedResults(query: "测试", rows: spotlightRows, totalMatched: 59,
                                   locationTitle: "此 Mac", fileType: nil, location: .local)
        XCTAssertEqual(pinned.rows(fileType: nil, location: .local).count, 59,
                       "「此 Mac」里的一整批 Spotlight 结果，钉住后必须原样还在")
        XCTAssertEqual(pinned.countText(matching: 59), "59 项")
    }

    func testSourceRootRequiresSameSourceAndPrefix() {
        let target = SearchTarget.sourceRoot(sourceID: "src1", root: "/Book")
        XCTAssertTrue(SearchResultFilter.matches(location: target, result: row("a.pdf", path: "/Book/a.pdf")))
        XCTAssertTrue(SearchResultFilter.matches(location: target, result: row("b", path: "/Book/子目录/b.pdf")))
        XCTAssertFalse(SearchResultFilter.matches(location: target, result: row("a.pdf", sourceID: "src2", path: "/Book/a.pdf")))
        XCTAssertFalse(SearchResultFilter.matches(location: target, result: row("c", path: "/Other/c.pdf")))
    }

    func testSiblingRootIsNotMatched() {
        let target = SearchTarget.sourceRoot(sourceID: "src1", root: "/示例共享")
        XCTAssertFalse(SearchResultFilter.matches(location: target,
                                                  result: row("a.pdf", path: "/示例共享2/a.pdf")))
        XCTAssertTrue(SearchResultFilter.matches(location: target,
                                                 result: row("a.pdf", path: "/示例共享/a.pdf")))
    }

    func testWholeRootMatchesEverything() {
        let target = SearchTarget.sourceRoot(sourceID: "src1", root: "/")
        XCTAssertTrue(SearchResultFilter.matches(location: target, result: row("a.pdf", path: "/Book/a.pdf")))
        XCTAssertTrue(SearchResultFilter.matches(location: target, result: row("b", path: "/深一层/目录/b.pdf")))
        XCTAssertFalse(SearchResultFilter.matches(location: target, result: row("a.pdf", sourceID: "src2", path: "/Book/a.pdf")))
    }

    func testTrailingSlashOnRootIsIgnored() {
        let target = SearchTarget.sourceRoot(sourceID: "src1", root: "/Book/")
        XCTAssertTrue(SearchResultFilter.matches(location: target, result: row("a.pdf", path: "/Book/a.pdf")))
    }

    func testLeadingSlashOnPathDoesNotMatter() {
        let target = SearchTarget.sourceRoot(sourceID: "src1", root: "/团队文档")
        XCTAssertTrue(SearchResultFilter.matches(location: target,
                                                 result: row("a.pdf", path: "团队文档/a.pdf")))
        XCTAssertTrue(SearchResultFilter.matches(location: target,
                                                 result: row("b.pdf", path: "/团队文档/子/b.pdf")))
    }

    func testRawSourceIdentifierIsNormalizedBeforeComparing() {
        let raw = "测试 来源"
        let protocolID = NASSourceConfig.protocolIdentifier(for: raw)
        XCTAssertNotEqual(raw, protocolID, "这条用例的前提就是两个 id 不一样")
        let target = SearchTarget.sourceRoot(sourceID: protocolID, root: "/Book")
        XCTAssertTrue(SearchResultFilter.matches(location: target,
                                                 result: row("a.pdf", sourceID: raw, path: "/Book/a.pdf")))
    }

    func testRowsApplyBothFiltersAndKeepOrder() {
        let rows = [
            row("a.pdf", path: "/Book/a.pdf"),
            row("b.docx", path: "/Book/b.docx"),
            row("c.pdf", path: "/Other/c.pdf"),
            row("d.pdf", path: "/Book/子/d.pdf"),
        ]
        let out = SearchResultFilter.rows(rows,
                                          fileType: pdf,
                                          location: .sourceRoot(sourceID: "src1", root: "/Book"))
        XCTAssertEqual(out.map(\.name), ["a.pdf", "d.pdf"], "顺序必须保持原样：排序在更早的一步就定了")
    }

    func testRowsWithNoFilterReturnsInputUntouched() {
        let rows = [row("a.pdf"), row("b", kind: "directory")]
        XCTAssertEqual(SearchResultFilter.rows(rows, fileType: nil, location: .unrestricted).map(\.name),
                       ["a.pdf", "b"])
    }
}

final class PinnedResultsFilterTests: XCTestCase {

    private var pdf: SearchFileTypeCatalog.FileType {
        SearchFileTypeCatalog.all.first { $0.id == "type:pdf" }!
    }

    private func row(_ name: String,
                     sourceID: String? = "src1",
                     path: String = "/Book/x") -> SearchResult {
        SearchResult(id: name, name: name, relativePath: path, sourceID: sourceID,
                     sourceName: "来源", kind: "file", size: 1, localURL: nil)
    }

    private func snapshot(_ rows: [SearchResult],
                          total: Int = 240,
                          fileType: SearchFileTypeCatalog.FileType? = nil,
                          location: SearchTarget = .unrestricted) -> PinnedResults {
        PinnedResults(query: "report", rows: rows, totalMatched: total,
                      locationTitle: nil, fileType: fileType, location: location)
    }

    func testSnapshotCarriesTheFiltersItWasPinnedWith() {
        let pinned = snapshot([row("a.pdf")], fileType: pdf, location: .sourceRoot(sourceID: "src1", root: "/Book"))
        XCTAssertEqual(pinned.fileType, pdf)
        XCTAssertEqual(pinned.location, .sourceRoot(sourceID: "src1", root: "/Book"))
    }

    func testRefilterStaysInsideTheSnapshot() {
        let pinned = snapshot([row("a.pdf"), row("b.docx"), row("c.pdf", path: "/Other/c.pdf")])
        let filtered = pinned.rows(fileType: pdf,
                                   location: .sourceRoot(sourceID: "src1", root: "/Book"))
        XCTAssertEqual(filtered.map(\.name), ["a.pdf"],
                       "既按类型又按位置筛；c.pdf 在根外，b.docx 类型不对")
    }

    func testVisibleCountMatchesRows() {
        let pinned = snapshot([row("a.pdf"), row("b.docx")])
        XCTAssertEqual(pinned.visibleCount(fileType: nil, location: .unrestricted), 2)
        XCTAssertEqual(pinned.visibleCount(fileType: pdf, location: .unrestricted), 1)
    }

    func testCountTextKeepsTheTotalAsDenominator() {
        let pinned = snapshot([row("a.pdf"), row("b.docx")], total: 240)
        XCTAssertEqual(pinned.countText, "2 / 240 项")
        XCTAssertEqual(pinned.countText(matching: 1), "1 / 240 项")
        XCTAssertEqual(snapshot([row("a.pdf")], total: 1).countText(matching: 1), "1 项")
    }

    func testWindowHeightFollowsFilteredRowCount() {
        let pinned = snapshot((0..<10).map { row("f\($0).pdf") })
        let full = pinned.windowHeight(rowCount: 10, rowHeight: 56)
        let one = pinned.windowHeight(rowCount: 1, rowHeight: 56)
        XCTAssertGreaterThan(full, one, "筛完只剩 1 行时窗口必须变矮，否则底下留一大片空玻璃")
        XCTAssertEqual(pinned.windowHeight(rowCount: 40, rowHeight: 56), full,
                       "钉住窗口最多 pinnedMaximumRows 行，多出来的走滚动")
        XCTAssertGreaterThan(pinned.windowHeight(rowCount: 0, rowHeight: 56), one - 56)
    }
}
