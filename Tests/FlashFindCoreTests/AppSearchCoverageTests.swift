import XCTest
@testable import FlashFindCore

final class AppSearchCoverageTests: XCTestCase {

    private func makeRoot(_ names: [String]) throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ff-app-cover-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for name in names {
            try FileManager.default.createDirectory(at: root.appendingPathComponent("\(name).app"),
                                                    withIntermediateDirectories: true)
        }
        return root
    }


    func testDefaultDirectoriesIncludeTheFoldersSystemAppsLiveIn() {
        let paths = Set(AppCatalog.defaultDirectories.map(\.path))
        XCTAssertTrue(paths.contains("/Applications"), "第三方 App 的主目录")
        XCTAssertTrue(paths.contains("/System/Applications"), "系统 App 的主目录")
        XCTAssertTrue(paths.contains("/System/Applications/Utilities"),
                      "终端、活动监视器、磁盘工具都在这里——少了它用户就搜不到终端")
        XCTAssertTrue(paths.contains("/System/Library/CoreServices/Applications"),
                      "钥匙串访问、目录实用工具在这里")
    }

    func testRealCatalogFindsTerminalWhichLivesUnderUtilities() throws {
        try XCTSkipUnless(FileManager.default.fileExists(atPath: "/System/Applications/Utilities/Terminal.app"),
                          "这台机器没有系统自带终端")
        let hits = AppCatalog.matches(AppCatalog.scan(), query: "terminal")
        XCTAssertEqual(hits.first?.url.lastPathComponent, "Terminal.app",
                       "搜 terminal 必须命中 /System/Applications/Utilities/Terminal.app")
    }

    func testAddingSubdirectoriesDidNotTurnScanIntoARecursiveWalk() throws {
        let root = try makeRoot(["Safari"])
        defer { try? FileManager.default.removeItem(at: root) }
        let inside = root.appendingPathComponent("Safari.app/Contents/Helpers/Updater.app")
        try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
        let found = AppCatalog.scan(directories: [root], displayName: { _ in nil })
        XCTAssertEqual(found.map(\.name), ["Safari"], "Helper.app 不该被翻出来")
    }


    func testScanUsesTheSpotlightNameAndKeepsTheFileStemAsAlias() throws {
        let root = try makeRoot(["Photos"])
        defer { try? FileManager.default.removeItem(at: root) }
        let found = AppCatalog.scan(directories: [root], displayName: { _ in "照片" })
        XCTAssertEqual(found.map(\.name), ["照片"], "显示名必须是本地化名，不是文件名")
        XCTAssertEqual(found.first?.aliases, ["Photos"], "文件名主干要留下来当别名")
        XCTAssertEqual(found.first?.matchKeys, ["照片", "Photos"])
    }

    func testScanFallsBackToTheFileStemWhenThereIsNoSpotlightName() throws {
        let root = try makeRoot(["Photos"])
        defer { try? FileManager.default.removeItem(at: root) }
        let found = AppCatalog.scan(directories: [root], displayName: { _ in nil })
        XCTAssertEqual(found.map(\.name), ["Photos"])
        XCTAssertEqual(found.first?.aliases, [], "名字就是文件名时，别名列没有意义")
    }

    func testNormalizeDisplayNameStripsTheBundleSuffix() {
        XCTAssertEqual(AppCatalog.normalizeDisplayName("照片.app"), "照片")
        XCTAssertEqual(AppCatalog.normalizeDisplayName("Safari浏览器.app"), "Safari浏览器")
        XCTAssertEqual(AppCatalog.normalizeDisplayName("Terminal"), "Terminal")
        XCTAssertEqual(AppCatalog.normalizeDisplayName("  终端.app "), "终端", "首尾空白先剥掉再判后缀")
    }

    func testNormalizeDisplayNameRejectsValuesThatWouldRenderBlank() {
        XCTAssertNil(AppCatalog.normalizeDisplayName(""))
        XCTAssertNil(AppCatalog.normalizeDisplayName(".app"))
        XCTAssertNil(AppCatalog.normalizeDisplayName("   "))
        XCTAssertNil(AppCatalog.normalizeDisplayName(nil))
    }


    func testLocalizedNameAndFileStemAreBothSearchable() {
        let photos = AppSearchCandidate(name: "照片",
                                        url: URL(fileURLWithPath: "/System/Applications/Photos.app"),
                                        aliases: ["Photos"])
        XCTAssertEqual(AppCatalog.matches([photos], query: "照片").map(\.name), ["照片"])
        XCTAssertEqual(AppCatalog.matches([photos], query: "photos").map(\.name), ["照片"])
        XCTAssertEqual(AppCatalog.matches([photos], query: "pho").map(\.name), ["照片"])
        XCTAssertTrue(AppCatalog.matches([photos], query: "outlook").isEmpty)
    }

    func testAliasExactMatchRanksZeroInsteadOfPrefix() {
        let safari = AppSearchCandidate(name: "Safari浏览器",
                                        url: URL(fileURLWithPath: "/Applications/Safari.app"),
                                        aliases: ["Safari"])
        XCTAssertEqual(AppCatalog.rank(for: safari, query: "Safari"), 0)
        XCTAssertEqual(AppCatalog.rank(for: safari, query: "safari浏览器"), 0)
        XCTAssertEqual(AppCatalog.rank(for: safari, query: "safar"), 1)
        XCTAssertNil(AppCatalog.rank(for: safari, query: "chrome"))
        XCTAssertNil(AppCatalog.rank(for: safari, query: "   "), "空查询不匹配任何东西")
    }

    @MainActor
    func testResultRowRankComesFromTheMatchedNameNotTheDisplayName() async {
        let safari = AppSearchCandidate(name: "Safari浏览器",
                                        url: URL(fileURLWithPath: "/Applications/Safari.app"),
                                        aliases: ["Safari"])
        let provider = AppSearchProvider(scan: { [safari] })
        var events: [ProviderEvent] = []
        await provider.search("safari", queryID: UUID()) { events.append($0) }
        XCTAssertEqual(events.last?.results.first?.name, "Safari浏览器", "显示名照旧用中文那个")
        XCTAssertEqual(events.last?.results.first?.rank, 0, "靠别名整名命中，rank 必须是 0")
    }


    @MainActor
    func testProviderReusesTheCatalogAcrossKeystrokes() async {
        let counter = ScanCounter()
        let provider = AppSearchProvider(scan: {
            counter.bump()
            return [AppSearchCandidate(name: "Safari", url: URL(fileURLWithPath: "/Applications/Safari.app"))]
        })
        for text in ["s", "sa", "saf", "safa"] {
            await provider.search(text, queryID: UUID()) { _ in }
        }
        XCTAssertEqual(counter.count, 1, "4 次输入只该扫 1 次目录")
    }

    @MainActor
    func testProviderRescansAfterTheCacheLifetime() async {
        let counter = ScanCounter()
        let provider = AppSearchProvider(cacheLifetime: 0, scan: {
            counter.bump()
            return [AppSearchCandidate(name: "Safari", url: URL(fileURLWithPath: "/Applications/Safari.app"))]
        })
        for text in ["s", "sa"] {
            await provider.search(text, queryID: UUID()) { _ in }
        }
        XCTAssertEqual(counter.count, 2, "寿命为 0 时每次都该重扫")
    }
}

private final class ScanCounter: @unchecked Sendable {
    private(set) var count = 0
    func bump() { count += 1 }
}
