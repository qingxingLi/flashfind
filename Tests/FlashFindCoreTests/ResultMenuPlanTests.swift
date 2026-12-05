import XCTest
@testable import FlashFindCore

final class ResultMenuPlanTests: XCTestCase {

    private func nasRow(_ id: String, target: SearchOpenTarget = .unavailable) -> SearchResult {
        var row = SearchResult(id: id, name: "报告.pdf", relativePath: "/vol1/1000/文档/报告.pdf",
                               sourceID: id, sourceName: id, kind: "file", size: nil, localURL: nil)
        row.sourceType = .nas
        row.openTarget = target
        return row
    }

    private func smbTarget() -> SearchOpenTarget {
        var components = URLComponents()
        components.scheme = "smb"; components.host = "fn.example.net"; components.path = "/共享文档/报告.pdf"
        return .smbLocation(components.url!)
    }

    private func webTarget() -> SearchOpenTarget {
        .webURL(URL(string: "https://openlist.example.net/A0002/%E6%8A%A5%E5%91%8A.pdf")!)
    }

    func testEveryNASRowGetsTheSameMenu() {
        let fnos = ResultMenuPlan.items(for: nasRow("fnos", target: smbTarget()))
        let synology = ResultMenuPlan.items(for: nasRow("synology"))
        let openlist = ResultMenuPlan.items(for: nasRow("openlist", target: webTarget()))
        XCTAssertEqual(Array(fnos.prefix(6)), Array(synology.prefix(6)),
                       "★ 飞牛与群晖的动作项必须一样（旧实现里只有飞牛有下载）")
        XCTAssertEqual(Array(fnos.prefix(6)), Array(openlist.prefix(6)),
                       "★ 飞牛与 OpenList 的动作项必须一样（旧实现里 OpenList 连「在 Finder 中显示」都没有）")
    }

    func testNASMenuCarriesBothDownloadAndFinderItems() {
        let items = ResultMenuPlan.items(for: nasRow("synology"))
        let expected: [ResultMenuItem] = [.open, .reveal, .quickLook, .downloadAndOpen, .downloadToFolder, .copyPath, .copyName]
        for item in expected {
            XCTAssertTrue(items.contains(item), "菜单里少了 \(item.rawValue)")
        }
    }

    func testWebLinkItemOnlyForRowsWithAWebTarget() {
        XCTAssertTrue(ResultMenuPlan.items(for: nasRow("openlist", target: webTarget())).contains(.copyWebLink))
        XCTAssertFalse(ResultMenuPlan.items(for: nasRow("synology")).contains(.copyWebLink))
    }

    func testLocalRowHasNoDownloadItems() {
        let local = SearchResult(id: "local", name: "报告.pdf", relativePath: "/Users/me/报告.pdf",
                                 sourceID: nil, sourceName: "此 Mac", kind: "file", size: nil,
                                 localURL: URL(fileURLWithPath: "/Users/me/报告.pdf"))
        let items = ResultMenuPlan.items(for: local)
        let expected: [ResultMenuItem] = [.open, .reveal, .quickLook, .copyPath, .copyName]
        XCTAssertEqual(items, expected)
    }

    func testSeparatorsOnlyBetweenSections() {
        let items = ResultMenuPlan.items(for: nasRow("fnos", target: smbTarget()))
        XCTAssertFalse(ResultMenuPlan.separatorBefore(items[0], in: items), "第一项前面不画线")
        XCTAssertTrue(ResultMenuPlan.separatorBefore(.downloadAndOpen, in: items))
        XCTAssertTrue(ResultMenuPlan.separatorBefore(.copyPath, in: items))
        XCTAssertFalse(ResultMenuPlan.separatorBefore(.open, in: items))
    }

    func testFnOSDownloadsThroughTheDeviceAPI() {
        XCTAssertEqual(ResultDownloadRouting.route(for: nasRow("fnos", target: smbTarget()), vendor: .fnos),
                       .deviceDownload, "飞牛有设备侧下载接口，不需要挂载")
    }

    func testSynologyDownloadsByCopyingTheMountedFile() {
        XCTAssertEqual(ResultDownloadRouting.route(for: nasRow("synology"), vendor: .synology), .localCopy)
    }

    func testWebOnlyRowExplainsWhyItCannotDownload() {
        guard case .unsupported(let message) = ResultDownloadRouting.route(
            for: nasRow("openlist", target: webTarget()), vendor: .openlist) else {
            return XCTFail("网页来源没有本地路径时不该谎称能下载")
        }
        XCTAssertTrue(message.contains("浏览器"), "要告诉用户接下来怎么做，而不是只说失败：\(message)")
    }

    func testWebRowWithLocalPathDownloadsByCopy() {
        XCTAssertEqual(ResultDownloadRouting.route(for: nasRow("openlist", target: webTarget()),
                                                   vendor: .openlist, hasLocalPath: true), .localCopy)
    }

    func testMissingSourceIsReported() {
        guard case .unsupported = ResultDownloadRouting.route(for: nasRow("gone"), vendor: nil) else {
            return XCTFail("来源下线时应报不可下载")
        }
    }
}
