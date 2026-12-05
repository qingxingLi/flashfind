import XCTest
@testable import FlashFindCore

final class SearchLocationTests: XCTestCase {

    private let local = "local_mac"
    private let apps = "local_apps"
    private let nasA = "nas-A"
    private let nasB = "nas-B"

    private func plan(target: SearchTarget,
                      includeLocal: Bool = false,
                      includeNAS: Bool = true,
                      includeApps: Bool = false,
                      candidates: [(String, Bool, Bool)]? = nil,
                      authorized: [String: [String]]? = nil)
        -> (ids: Set<String>, limit: SearchRootLimit?) {
        let result = SearchRequestPlan(
            localSourceID: local,
            appSourceID: apps,
            includeLocal: includeLocal,
            includeApps: includeApps,
            includeNAS: includeNAS,
            nasCandidates: (candidates ?? [(nasA, true, true), (nasB, true, true)])
                .map { (sourceID: $0.0, ready: $0.1, enabled: $0.2) },
            target: target,
            authorizedRoots: authorized ?? [nasA: ["/照片", "/文档"], nasB: ["/备份"]])
        return (result.sourceIDs, result.rootLimit)
    }

    func testUnrestrictedKeepsOriginalBehaviour() {
        let result = plan(target: .unrestricted, includeLocal: true)
        XCTAssertEqual(result.ids, [local, nasA, nasB])
        XCTAssertNil(result.limit, "不限定位置时不该产生根限定")
    }

    func testLocalTargetSkipsNAS() {
        let result = plan(target: .local, includeLocal: true)
        XCTAssertEqual(result.ids, [local])
        XCTAssertFalse(result.ids.contains(nasA))
        XCTAssertFalse(result.ids.contains(nasB))
    }

    func testLocalTargetStillIncludesApps() {
        let result = plan(target: .local, includeLocal: true, includeApps: true)
        XCTAssertEqual(result.ids, [local, apps])
    }

    func testLocalTargetRespectsLocalSwitch() {
        let result = plan(target: .local, includeLocal: false)
        XCTAssertTrue(result.ids.isEmpty)
    }

    func testSourceRootTargetRequestsOnlyThatSourceAndRoot() {
        let result = plan(target: .sourceRoot(sourceID: nasA, root: "/照片"))
        XCTAssertEqual(result.ids, [nasA])
        XCTAssertFalse(result.ids.contains(nasB))
        XCTAssertEqual(result.limit?.sourceID, nasA)
        XCTAssertEqual(result.limit?.roots, ["/照片"], "根集合必须只剩选中的那一个")
    }

    func testSourceRootTargetRespectsMasterSwitch() {
        let result = plan(target: .sourceRoot(sourceID: nasA, root: "/照片"), includeNAS: false)
        XCTAssertTrue(result.ids.isEmpty)
        XCTAssertNil(result.limit)
    }

    func testSourceRootTargetRespectsPerSourceSwitch() {
        let result = plan(target: .sourceRoot(sourceID: nasA, root: "/照片"),
                          candidates: [(nasA, true, false), (nasB, true, true)])
        XCTAssertTrue(result.ids.isEmpty, "被关掉的来源不能因为位置限定而复活")
    }

    func testSourceRootTargetRespectsReadiness() {
        let result = plan(target: .sourceRoot(sourceID: nasA, root: "/照片"),
                          candidates: [(nasA, false, true)])
        XCTAssertTrue(result.ids.isEmpty)
    }

    func testUnAuthorizedRootIsRejected() {
        let result = plan(target: .sourceRoot(sourceID: nasA, root: "/别人的秘密"))
        XCTAssertTrue(result.ids.isEmpty)
        XCTAssertNil(result.limit)
    }

    func testSourceWithoutAuthorizedRootsIsRejected() {
        let result = plan(target: .sourceRoot(sourceID: nasA, root: "/照片"),
                          authorized: [:])
        XCTAssertTrue(result.ids.isEmpty)
    }

    func testSourceRootTargetSkipsLocal() {
        let result = plan(target: .sourceRoot(sourceID: nasA, root: "/照片"), includeLocal: true)
        XCTAssertEqual(result.ids, [nasA])
        XCTAssertFalse(result.ids.contains(local))
    }
}

final class SearchCommandCatalogTests: XCTestCase {

    private func source(id: String,
                        name: String,
                        roots: [String],
                        ready: Bool = true) -> SearchCommandCatalog.SourceEntry {
        SearchCommandCatalog.SourceEntry(sourceID: id, displayName: name, roots: roots, ready: ready)
    }

    private func locationItems(sources: [SearchCommandCatalog.SourceEntry],
                               includeLocal: Bool = true,
                               includeSettings: Bool = true) -> [SearchCommandItem] {
        SearchCommandCatalog.items(kind: .location, sources: sources,
                                   includeLocal: includeLocal, includeSettings: includeSettings)
    }

    func testLocationItemsOrder() {
        let items = locationItems(sources: [source(id: "nas-A", name: "群晖 NAS", roots: ["/照片", "/文档"])])
        XCTAssertEqual(items.map(\.id), [
            SearchCommandCatalog.allItemID,
            SearchCommandCatalog.localItemID,
            "target:nas-A:/照片",
            "target:nas-A:/文档",
            SearchCommandCatalog.settingsItemID,
        ])
    }

    func testOfflineSourceIsStillListedWithAStatusSubtitle() {
        let items = locationItems(sources: [source(id: "nas-A", name: "群晖 NAS",
                                                   roots: ["/照片"], ready: false)],
                                  includeLocal: false)
        let root = items.first { $0.id == "target:nas-A:/照片" }
        XCTAssertNotNil(root, "未连接的来源也必须出现在位置面板里")
        XCTAssertEqual(root?.subtitle, "群晖 NAS · 未连接")

        XCTAssertEqual(root?.action, .search(.sourceRoot(sourceID: "nas-A", root: "/照片")))
    }

    func testOnlineSourceSubtitleCarriesNoStatusSuffix() {
        let items = locationItems(sources: [source(id: "nas-A", name: "群晖 NAS",
                                                   roots: ["/照片"], ready: true)],
                                  includeLocal: false, includeSettings: false)
        XCTAssertEqual(items.first { $0.id == "target:nas-A:/照片" }?.subtitle, "群晖 NAS")
    }

    func testAllItemAlwaysPresent() {
        let items = locationItems(sources: [], includeLocal: false, includeSettings: false)
        XCTAssertEqual(items.map(\.id), [SearchCommandCatalog.allItemID])
    }

    func testItemTitleAndSubtitle() {
        let items = locationItems(sources: [source(id: "nas-A", name: "群晖 NAS", roots: ["/照片"])],
                                  includeLocal: false, includeSettings: false)
        let root = items.first { $0.id == "target:nas-A:/照片" }
        XCTAssertEqual(root?.title, "照片")
        XCTAssertEqual(root?.subtitle, "群晖 NAS")
        XCTAssertEqual(root?.action, .search(.sourceRoot(sourceID: "nas-A", root: "/照片")))
    }

    func testFileTypeItems() {
        let items = SearchCommandCatalog.items(kind: .fileType, sources: [], includeLocal: true)
        XCTAssertEqual(items.count, 10, "九条类型 + 打开设置")
        XCTAssertEqual(items.map(\.title),
                       ["pdf", "word", "excel", "ppt", "照片", "视频", "音乐", "压缩包", "文档", "打开设置…"])
        XCTAssertEqual(items.last?.id, SearchCommandCatalog.settingsItemID)
    }

    func testEveryRootOfOneSourceIsListed() {
        let items = locationItems(sources: [source(id: "ol", name: "openlist",
                                                   roots: ["/A0001", "/A0002", "/A0003", "/A0004"])])
        let roots = items.filter {
            if case .search(.sourceRoot) = $0.action { return true }
            return false
        }
        XCTAssertEqual(roots.map(\.title), ["A0001", "A0002", "A0003", "A0004"],
                       "同一个来源的四个搜索根必须全在候选里，不能只留第一个")
        XCTAssertEqual(roots.map(\.subtitle), Array(repeating: "openlist", count: 4))
    }

    func testVisibleRowsCoverEveryNumberedCandidate() {
        XCTAssertGreaterThanOrEqual(SearchCommandCatalog.maximumVisibleRows,
                                    SearchCommandNumbering.numberedLimit + 1,
                                    "行数上限至少覆盖 1–9 与 0")

        let items = locationItems(sources: [
            source(id: "ol", name: "openlist", roots: ["/A0001", "/A0002", "/A0003", "/A0004"]),
            source(id: "syn", name: "群晖", roots: ["/照片", "/文档", "/备份"]),
        ])
        XCTAssertEqual(items.count, SearchCommandCatalog.maximumVisibleRows)
        var keys: [Int?] = []
        for index in items.indices { keys.append(SearchCommandNumbering.key(for: index, in: items)) }
        XCTAssertEqual(keys, [1, 2, 3, 4, 5, 6, 7, 8, 9, 0],
                       "前九条按顺序 1–9，「打开设置」固定 0")
        XCTAssertEqual(SearchCommandNumbering.index(forKey: 0, in: items), items.count - 1)
        XCTAssertEqual(SearchCommandNumbering.index(forKey: 9, in: items),
                       items.count - 2, "数字 9 是第九个带编号的候选（这里正是第三个搜索根「备份」）")
    }

    func testNumberingStaysCorrectBeyondOneScreen() {
        let items = locationItems(sources: [
            source(id: "ol", name: "openlist",
                   roots: ["/A0001", "/A0002", "/A0003", "/A0004", "/A0005"]),
            source(id: "syn", name: "群晖", roots: ["/照片", "/文档", "/备份", "/归档"]),
        ])
        XCTAssertGreaterThan(items.count, SearchCommandCatalog.maximumVisibleRows,
                             "这个用例的前提就是候选超过一屏")
        XCTAssertEqual(SearchCommandNumbering.key(for: items.count - 1, in: items), 0,
                       "「打开设置」无论排第几都是 0")
        XCTAssertNil(SearchCommandNumbering.key(for: SearchCommandCatalog.maximumVisibleRows - 1, in: items),
                     "第十条带编号的候选之后不再给数字（只能滚动或用方向键）")
        XCTAssertEqual(SearchCommandNumbering.index(forKey: 0, in: items), items.count - 1,
                       "0 必须仍能选中排在最末尾的「打开设置」")
    }

    func testEveryFileTypeCarriesAFormatWordTheVocabularyKnows() {
        for type in SearchFileTypeCatalog.all {
            guard let extensions = FileFormatVocabulary.extensions(for: type.formatWord) else {
                return XCTFail("「\(type.title)」的格式词 \(type.formatWord) 不在词汇表里")
            }
            XCTAssertFalse(extensions.isEmpty, "\(type.title) 解析不出任何扩展名")
        }
    }

    func testBothPalettesEndWithSettings() {
        let location = locationItems(sources: [source(id: "nas-A", name: "NAS", roots: ["/照片"])])
        let fileType = SearchCommandCatalog.items(kind: .fileType, sources: [], includeLocal: true)
        XCTAssertEqual(location.last?.action, .openSettings)
        XCTAssertEqual(fileType.last?.action, .openSettings)
    }

    func testSettingsItemAction() {
        let items = locationItems(sources: [])
        let settings = items.first { $0.id == SearchCommandCatalog.settingsItemID }
        XCTAssertEqual(settings?.action, .openSettings)
    }

    func testEmptyFilterReturnsAll() {
        let items = locationItems(sources: [source(id: "nas-A", name: "群晖 NAS", roots: ["/照片"])])
        XCTAssertEqual(SearchCommandCatalog.filter(items, by: "").count, items.count)
        XCTAssertEqual(SearchCommandCatalog.filter(items, by: "   ").count, items.count)
    }

    func testFilterMatchesTitleOrSubtitleIgnoringCase() {
        let items = locationItems(sources: [source(id: "nas-A", name: "Synology NAS", roots: ["/Photos"])],
                                  includeLocal: false)
        XCTAssertEqual(SearchCommandCatalog.filter(items, by: "photo").map(\.id), ["target:nas-A:/Photos"])
        XCTAssertEqual(SearchCommandCatalog.filter(items, by: "synology").map(\.id), ["target:nas-A:/Photos"])
    }

    func testNoMatchReturnsEmpty() {
        let items = locationItems(sources: [])
        XCTAssertTrue(SearchCommandCatalog.filter(items, by: "不存在的名字").isEmpty)
    }

    func testFilterIsSubstringNotFuzzy() {
        let items = locationItems(sources: [source(id: "nas-A", name: "NAS", roots: ["/照片", "/影片", "/照片索引"])],
                                  includeLocal: false, includeSettings: false)
        XCTAssertEqual(SearchCommandCatalog.filter(items, by: "照片").map(\.id),
                       ["target:nas-A:/照片", "target:nas-A:/照片索引"])
        XCTAssertTrue(SearchCommandCatalog.filter(items, by: "照引").isEmpty,
                      "subsequence 匹配会把「照片索引」也算进来")
    }

    func testRootName() {
        XCTAssertEqual(SearchTargetLabel.rootName("/照片"), "照片")
        XCTAssertEqual(SearchTargetLabel.rootName("照片"), "照片")
        XCTAssertEqual(SearchTargetLabel.rootName("/"), "/")
        XCTAssertEqual(SearchTargetLabel.rootName(""), "")
    }

    func testFnOSVolumeRootsGetDistinctNames() {
        XCTAssertEqual(SearchTargetLabel.rootName("/vol1/1000"), "存储空间 1")
        XCTAssertEqual(SearchTargetLabel.rootName("/vol2/1000"), "存储空间 2")
        XCTAssertEqual(NASScopeLabel.text(for: "/vol1/1000"), "存储空间 1")
        XCTAssertEqual(NASSourceRowModel.scopeDisplayName("/vol2/1000"), "存储空间 2")

        XCTAssertEqual(NASScopeLabel.text(for: "/vol1/1000/照片"), "vol1/1000/照片")
        XCTAssertEqual(SearchTargetLabel.rootName("/vol1/1000/照片"), "照片")
        XCTAssertEqual(NASScopeLabel.text(for: "/示例共享"), "示例共享")
    }

    func testTargetLabel() {
        XCTAssertNil(SearchTargetLabel.label(for: .unrestricted))
        XCTAssertEqual(SearchTargetLabel.label(for: .local), "此 Mac")
        XCTAssertEqual(SearchTargetLabel.label(for: .sourceRoot(sourceID: "nas-A", root: "/照片")), "照片")
    }
}

final class SearchCommandNumberingTests: XCTestCase {

    private func palette(count: Int) -> [SearchCommandItem] {
        var items: [SearchCommandItem] = (0..<count).map {
            SearchCommandItem(id: "item-\($0)", title: "项\($0)", action: .search(.local))
        }
        items.append(SearchCommandItem(id: SearchCommandCatalog.settingsItemID,
                                        title: "打开设置…", action: .openSettings))
        return items
    }

    func testNumberingIsSequentialWithZeroForSettings() {
        let items = palette(count: 4)
        XCTAssertEqual((0..<4).map { SearchCommandNumbering.key(for: $0, in: items) }, [1, 2, 3, 4])
        XCTAssertEqual(SearchCommandNumbering.key(for: 4, in: items), 0, "打开设置固定是 0")
    }

    func testZeroAlwaysResolvesToSettings() {
        let items = palette(count: 4)
        XCTAssertEqual(SearchCommandNumbering.index(forKey: 0, in: items), 4)
        XCTAssertEqual(items[SearchCommandNumbering.index(forKey: 0, in: items)!].id,
                       SearchCommandCatalog.settingsItemID)
    }

    func testKeyAndIndexRoundTrip() {
        let items = palette(count: 6)
        for index in items.indices {
            guard let key = SearchCommandNumbering.key(for: index, in: items) else { continue }
            XCTAssertEqual(SearchCommandNumbering.index(forKey: key, in: items), index)
        }
    }

    func testBeyondNineHasNoNumber() {
        let items = palette(count: 12)
        XCTAssertEqual(SearchCommandNumbering.key(for: 8, in: items), 9)
        XCTAssertNil(SearchCommandNumbering.key(for: 9, in: items), "第十条不该再有数字")
        XCTAssertEqual(SearchCommandNumbering.key(for: 12, in: items), 0, "设置仍然是 0")
        XCTAssertNil(SearchCommandNumbering.index(forKey: 9, in: palette(count: 2)))
    }

    func testOutOfRangeKeyResolvesToNil() {
        let items = palette(count: 2)
        XCTAssertNil(SearchCommandNumbering.index(forKey: 7, in: items))
        XCTAssertNil(SearchCommandNumbering.index(forKey: -1, in: items))
    }

    func testNumberingIsRecomputedAfterFiltering() {
        let items = palette(count: 9)
        let filtered = SearchCommandCatalog.filter(items, by: "项1")
        XCTAssertEqual(filtered.count, 1)
        XCTAssertEqual(SearchCommandNumbering.key(for: 0, in: filtered), 1)
        XCTAssertEqual(SearchCommandNumbering.index(forKey: 1, in: filtered), 0)
    }
}

final class SearchTokenBarTests: XCTestCase {

    private let pdf = SearchFileTypeCatalog.all.first { $0.id == "type:pdf" }!
    private let photo = SearchFileTypeCatalog.all.first { $0.id == "type:photo" }!

    func testEmptyBar() {
        let bar = SearchTokenBar.empty
        XCTAssertTrue(bar.isEmpty)
        XCTAssertTrue(bar.labels.isEmpty)
        XCTAssertEqual(bar.searchText(keyword: "报告"), "报告")
    }

    func testLocationAndFileTypeStack() {
        var bar = SearchTokenBar.empty
        bar.setLocation(.sourceRoot(sourceID: "nas-A", root: "/照片"))
        bar.setFileType(pdf)
        XCTAssertEqual(bar.labels, ["照片", "pdf"])
        XCTAssertFalse(bar.isEmpty)
    }

    func testSearchTextAppendsFormatWord() {
        var bar = SearchTokenBar.empty
        bar.setFileType(pdf)
        XCTAssertEqual(bar.searchText(keyword: "报告"), "报告 pdf")
    }

    func testSearchTextWithOnlyFileType() {
        var bar = SearchTokenBar.empty
        bar.setFileType(pdf)
        XCTAssertEqual(bar.searchText(keyword: ""), "pdf")
        XCTAssertEqual(bar.searchText(keyword: "   "), "pdf")
    }

    func testSearchTextIsParsedAsFormatFilter() {
        var bar = SearchTokenBar.empty
        bar.setFileType(pdf)
        let parsed = SearchQueryParser.parse(bar.searchText(keyword: "年报"))
        XCTAssertEqual(parsed.terms, ["年报"], "关键词不该被类型词污染")
        XCTAssertTrue(parsed.hasFormatFilter)
        XCTAssertTrue(parsed.extensions.contains("pdf"))
    }

    func testBackspaceDoesNotStealKeyWhenKeywordPresent() {
        var bar = SearchTokenBar.empty
        bar.setFileType(pdf)
        XCTAssertNil(bar.slotToRemoveOnBackspace(keywordEmpty: false))
    }

    func testBackspaceRemovesLastSetFirst() {
        var bar = SearchTokenBar.empty
        bar.setLocation(.sourceRoot(sourceID: "nas-A", root: "/照片"))
        bar.setFileType(pdf)
        XCTAssertEqual(bar.slotToRemoveOnBackspace(keywordEmpty: true), .fileType)
        bar.clear(.fileType)
        XCTAssertEqual(bar.slotToRemoveOnBackspace(keywordEmpty: true), .location)
        bar.clear(.location)
        XCTAssertNil(bar.slotToRemoveOnBackspace(keywordEmpty: true))
    }

    func testLocationDoesNotChangeSearchText() {
        var bar = SearchTokenBar.empty
        bar.setLocation(.sourceRoot(sourceID: "nas-A", root: "/照片"))
        XCTAssertEqual(bar.searchText(keyword: "报告"), "报告")
    }

    func testTokensCarryTheirOwnSlot() {
        var bar = SearchTokenBar.empty
        bar.setLocation(.sourceRoot(sourceID: "nas-A", root: "/照片"))
        bar.setFileType(pdf)
        XCTAssertEqual(bar.tokens.map(\.slot), [.location, .fileType])
        XCTAssertEqual(bar.tokens.map(\.label), ["照片", "pdf"])
    }

    func testTappingLocationTokenClearsOnlyLocation() {
        var bar = SearchTokenBar.empty
        bar.setLocation(.sourceRoot(sourceID: "nas-A", root: "/照片"))
        bar.setFileType(pdf)
        bar.clear(.location)
        XCTAssertNil(bar.locationLabelText, "位置应被清掉")
        XCTAssertEqual(bar.fileType?.id, pdf.id, "类型必须还在")
    }

    func testTappingFileTypeTokenClearsOnlyFileType() {
        var bar = SearchTokenBar.empty
        bar.setLocation(.sourceRoot(sourceID: "nas-A", root: "/照片"))
        bar.setFileType(pdf)
        bar.clear(.fileType)
        XCTAssertNil(bar.fileType)
        XCTAssertEqual(bar.tokens.map(\.slot), [.location], "位置必须还在")
    }

    func testTapClearIsNotGatedByKeyword() {
        var bar = SearchTokenBar.empty
        bar.setFileType(pdf)

        XCTAssertNil(bar.slotToRemoveOnBackspace(keywordEmpty: false))

        bar.clear(.fileType)
        XCTAssertTrue(bar.isEmpty, "点了就该删掉，与输入框里有没有字无关")
    }

    func testTokensWithOnlyFileType() {
        var bar = SearchTokenBar.empty
        bar.setFileType(photo)
        XCTAssertEqual(bar.tokens.map(\.slot), [.fileType])
    }
}

private extension SearchTokenBar {

    var locationLabelText: String? { SearchTargetLabel.label(for: location) }
}
