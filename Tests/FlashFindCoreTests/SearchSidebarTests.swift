import XCTest
@testable import FlashFindCore

final class SearchSidebarTests: XCTestCase {

    private func items(includeLocal: Bool = true,
                       sources: [SearchCommandCatalog.SourceEntry] = []) -> [SearchCommandItem] {
        SearchCommandCatalog.items(kind: .location, sources: sources, includeLocal: includeLocal)
    }

    private let nas = SearchCommandCatalog.SourceEntry(sourceID: "nas-a",
                                                       displayName: "公司 NAS",
                                                       roots: ["/Book", "/Photo"],
                                                       ready: true)
    private let offline = SearchCommandCatalog.SourceEntry(sourceID: "nas-b",
                                                           displayName: "家里的 NAS",
                                                           roots: ["/Share"],
                                                           ready: false)

    func testEntriesOnlyCarryLocationItems() {
        let entries = SearchSidebar.entries(from: items(includeLocal: true, sources: [nas]))
        XCTAssertEqual(entries.map(\.title), ["全部位置", "此 Mac", "Book", "Photo"])
        XCTAssertFalse(entries.contains { $0.title.contains("设置") },
                       "「打开设置…」不是位置，出现在侧边栏里会变成一条点了跳走的怪东西")
        XCTAssertEqual(entries.count, 4, "全部 + 本机 + 两个根")
    }

    func testOfflineSourcesStayVisibleWithAStatusSubtitle() {
        let entries = SearchSidebar.entries(from: items(includeLocal: true, sources: [nas, offline]))
        let home = entries.first { $0.title == "Share" }
        XCTAssertNotNil(home, "★ 未连接的来源被藏掉了：重启后用户会以为位置没了")
        XCTAssertEqual(home?.subtitle, "家里的 NAS · 未连接")
        XCTAssertEqual(entries.first { $0.title == "Book" }?.subtitle, "公司 NAS",
                       "已连接的来源副标题只写名字，不写状态")
    }

    func testLocalRowOnlyWhenLocalSearchIsOn() {
        let entries = SearchSidebar.entries(from: items(includeLocal: false, sources: []))
        XCTAssertEqual(entries.map(\.title), ["全部位置"])
    }

    func testSelectedIDMapsEveryTarget() {
        let entries = SearchSidebar.entries(from: items(includeLocal: true, sources: [nas]))
        XCTAssertEqual(SearchSidebar.selectedID(for: .unrestricted, in: entries),
                       SearchCommandCatalog.allItemID)
        XCTAssertEqual(SearchSidebar.selectedID(for: .local, in: entries),
                       SearchCommandCatalog.localItemID)
        XCTAssertEqual(SearchSidebar.selectedID(for: .sourceRoot(sourceID: "nas-a", root: "/Book"),
                                                in: entries),
                       SearchCommandCatalog.locationItemID(sourceID: "nas-a", root: "/Book"))
    }

    func testVanishedRootHighlightsNothing() {
        let entries = SearchSidebar.entries(from: items(includeLocal: true, sources: [nas]))
        XCTAssertNil(SearchSidebar.selectedID(for: .sourceRoot(sourceID: "nas-a", root: "/Gone"),
                                              in: entries),
                     "★ 找不到就必须返回 nil，不许假装选中了「全部」")
        XCTAssertNil(SearchSidebar.selectedID(for: .local,
                                              in: SearchSidebar.entries(from: items(includeLocal: false))),
                     "本机搜索关掉后，「此 Mac」那一行不存在，也不该高亮")
    }

    func testEveryLocationRowShowsItsSourceName() {
        let entries = SearchSidebar.entries(from: items(includeLocal: true, sources: [nas, offline]))
        XCTAssertEqual(entries.map(\.title), ["全部位置", "此 Mac", "Book", "Photo", "Share"])

        let twoRoots = entries.filter { $0.title == "Book" || $0.title == "Photo" }
        XCTAssertEqual(twoRoots.map(\.subtitle), ["公司 NAS", "公司 NAS"],
                       "★ 同一台 NAS 的两个根，第二行也必须写着来源名（否则就是用户报的那片空白）")
        XCTAssertEqual(SearchSidebar.subtitleRows(entries), [false, false, true, true, true],
                       "★ 只有真正没有副标题的行（「全部位置」「此 Mac」）才不画第二行字")

        let offlineTwoRoots = SearchCommandCatalog.SourceEntry(sourceID: "nas-c",
                                                              displayName: "书房的 NAS",
                                                              roots: ["/A0001", "/A0002"],
                                                              ready: false)
        let offlineEntries = SearchSidebar.entries(from: items(includeLocal: true,
                                                              sources: [offlineTwoRoots]))
        XCTAssertEqual(offlineEntries.filter { $0.subtitle != nil }.map(\.subtitle),
                       ["书房的 NAS · 未连接", "书房的 NAS · 未连接"],
                       "★ 状态跟着每一行走：第二行看不出「未连接」＝ 用户点了没反应也不知道为什么")
    }

    func testOrderFollowsTheGivenItems() {
        let reversed = items(includeLocal: true, sources: [nas]).reversed().filter {
            if case .search = $0.action { return true } else { return false }
        }
        let entries = SearchSidebar.entries(from: Array(reversed))
        XCTAssertEqual(entries.map(\.title), ["Photo", "Book", "此 Mac", "全部位置"],
                       "侧边栏不许自己再排一遍：顺序只有一份（命令面板那份）")
    }

    func testEmptyHintNamesTheLocation() {
        let plain = SearchEmptyHint.detail(locationTitle: nil)
        XCTAssertFalse(plain.contains("“”"), "没限定位置时不该出现一对空引号：\(plain)")
        XCTAssertTrue(plain.contains("换个位置"), "给了侧边栏，就该提示「换个位置」这条出路：\(plain)")
        XCTAssertTrue(plain.contains("试试更短的关键词"),
                      "「换短关键词」这条可操作建议必须留着：\(plain)")

        let limited = SearchEmptyHint.detail(locationTitle: "Book")
        XCTAssertTrue(limited.contains("“Book”"), "★ 必须点明是哪个位置没找到：\(limited)")
        XCTAssertTrue(limited.contains("换回“全部位置”"),
                      "限定了位置就要给「换回全部位置」这条出路（写成「全部」会与类型条那段撞名）：\(limited)")
        XCTAssertNotEqual(plain, limited, "有没有限定位置，说的不是同一句话")
    }

    func testEmptyHintTitleCarriesTheQuery() {
        XCTAssertEqual(SearchEmptyHint.title(query: "报告"), "没有找到“报告”")
    }

    func testEmptyStateActionsOnlyListWhatCanBeUndone() {
        XCTAssertEqual(SearchEmptyHint.actions(hasFileType: false, hasLocation: false), [])
        XCTAssertEqual(SearchEmptyHint.actions(hasFileType: true, hasLocation: false), [.clearFileType])
        XCTAssertEqual(SearchEmptyHint.actions(hasFileType: false, hasLocation: true), [.widenLocation])

        XCTAssertEqual(SearchEmptyHint.actions(hasFileType: true, hasLocation: true),
                       [.clearFileType, .widenLocation])
    }

    func testEmptyStateActionTitles() {
        XCTAssertEqual(SearchEmptyHint.Action.clearFileType.title, "不限文件类型")
        XCTAssertEqual(SearchEmptyHint.Action.widenLocation.title, "换回全部位置")

        let detail = SearchEmptyHint.detail(locationTitle: "Book")
        XCTAssertTrue(detail.contains("全部位置"), "正文要给出「全部位置」这条出路：\(detail)")
        XCTAssertTrue(SearchEmptyHint.Action.widenLocation.title.contains("全部位置"),
                      "按钮名与正文必须指的是同一件事")
    }

    func testUnrestrictedHasNoLimitTitle() {
        let entries = SearchSidebar.entries(from: items(includeLocal: true, sources: [nas]))
        XCTAssertNil(SearchSidebar.limitedLocationTitle(for: .unrestricted, in: entries),
                     "★ 没限定位置时不许有「限定名」，「全部位置」只是那一行的名字")
        XCTAssertEqual(SearchSidebar.limitedLocationTitle(for: .sourceRoot(sourceID: "nas-a", root: "/Book"),
                                                           in: entries),
                       "Book")
        XCTAssertEqual(SearchSidebar.limitedLocationTitle(for: .local, in: entries), "此 Mac")
    }

    func testSidebarStaysInsideTheModuleWidth() {
        XCTAssertGreaterThan(SearchModuleLayout.sidebarWidth, 80, "太窄放不下「全部位置」")
        XCTAssertLessThan(SearchModuleLayout.sidebarWidth, 200, "太宽会把结果区挤成一条")
        XCTAssertLessThan(SearchModuleLayout.sidebarRowHeight, SearchModuleLayout.typeBarHeight + 1,
                          "侧边栏行高不该比类型条还高，否则一屏放不下几个位置")
    }
}
