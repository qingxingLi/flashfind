import XCTest
@testable import FlashFindCore

@MainActor
final class LocalFolderModeWiringTests: XCTestCase {

    private var scratchRoot: URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("ff2-foldermode", isDirectory: true)
    }

    private func scratch() throws -> URL {
        let root = scratchRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func cleanUpScratch() { try? FileManager.default.removeItem(at: scratchRoot) }

    private func write(_ name: String, in directory: URL) throws {
        try Data("fixture".utf8).write(to: directory.appendingPathComponent(name))
    }

    private func events(of provider: LocalSearchProvider, _ text: String) async -> [ProviderEvent] {
        var collected: [ProviderEvent] = []
        await provider.search(text, queryID: UUID()) { collected.append($0) }
        return collected
    }

    private func provider(mode: LocalSearchMode, folders: [URL]) -> LocalSearchProvider {
        let provider = LocalSearchProvider()
        provider.mode = mode
        provider.folders = folders
        return provider
    }

    func testSelectedFoldersModeTraversesTheChosenDirectory() async throws {
        let directory = try scratch()
        defer { cleanUpScratch() }
        try write("知识库.txt", in: directory)

        let result = await events(of: provider(mode: .selectedFolders, folders: [directory]), "知识库").last

        XCTAssertEqual(result?.state, .completed, "文件夹模式不该失败——它根本不依赖系统索引")
        XCTAssertEqual(result?.results.map(\.name), ["知识库.txt"],
                      "临时目录不在 Spotlight 索引里，只有真遍历才找得到")
    }

    func testSelectedFoldersResultsAreMarkedAsFolderScope() async throws {
        let directory = try scratch()
        defer { cleanUpScratch() }
        try write("知识库.txt", in: directory)

        let result = await events(of: provider(mode: .selectedFolders, folders: [directory]), "知识库").last

        XCTAssertEqual(result?.results.first?.sourceName, "本机·已选文件夹")
    }

    func testSelectedFoldersModeRejectsFileSystemRoot() async throws {
        defer { cleanUpScratch() }
        let result = await events(of: provider(mode: .selectedFolders, folders: [URL(fileURLWithPath: "/")]),
                                  "知识库").last

        XCTAssertEqual(result?.state, .failed)
        XCTAssertTrue(result?.message?.contains("文件系统根目录") == true,
                      "拿到的却是：\(result?.message ?? "无")")
    }

    func testSelectedFoldersWithoutAnyFolderSaysSo() async throws {
        defer { cleanUpScratch() }
        let result = await events(of: provider(mode: .selectedFolders, folders: []), "知识库").last

        XCTAssertEqual(result?.state, .failed)
        XCTAssertTrue(result?.message?.contains("不会自动扫描全盘") == true,
                      "拿到的却是：\(result?.message ?? "无")")
    }

    func testFolderModeHonorsFormatFilter() async throws {
        let directory = try scratch()
        defer { cleanUpScratch() }
        try write("报告.pptx", in: directory)
        try write("报告.docx", in: directory)
        try write("报告.md", in: directory)

        let result = await events(of: provider(mode: .selectedFolders, folders: [directory]), "报告 ppt").last

        XCTAssertEqual(result?.results.map(\.name), ["报告.pptx"])
    }

    func testFolderModeAcceptsFormatOnlyQuery() async throws {
        let directory = try scratch()
        defer { cleanUpScratch() }
        try write("季度报告.pptx", in: directory)
        try write("季度报告.docx", in: directory)

        let result = await events(of: provider(mode: .selectedFolders, folders: [directory]), "ppt").last

        XCTAssertEqual(result?.results.map(\.name), ["季度报告.pptx"])
    }

    func testSpotlightModeDoesNotPretendToBeFolderScope() async throws {
        let directory = try scratch()
        defer { cleanUpScratch() }
        try write("知识库.txt", in: directory)

        let result = await events(of: provider(mode: .spotlight, folders: [directory]), "知识库").last

        XCTAssertNotEqual(result?.results.first?.sourceName, "本机·已选文件夹",
                         "整台 Mac 模式不该产出文件夹遍历的结果")
    }

    func testCancellationReachesTheBackgroundTraversal() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("Sources/FlashFindCore/LocalSearchProvider.swift"),
                                encoding: .utf8)
        let code = source.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
        XCTAssertTrue(code.contains("final class LocalSearchProvider"),
                      "没读到 LocalSearchProvider.swift，下面的断言会假绿")
        XCTAssertTrue(code.contains("folderTask?.cancel()"),
                      "取消必须传到后台遍历，否则作废的那次搜索会继续跑满预算")
    }

    func testWholeMacSearchDoesNotForwardResidualFolders() throws {
        let source = try String(contentsOf: sourceRoot
            .appendingPathComponent("Sources/FlashFindCore/LocalSearchProvider.swift"), encoding: .utf8)
        let code = codeOnly(source)
        XCTAssertTrue(code.contains("final class LocalSearchProvider"),
                      "没读到 LocalSearchProvider.swift，下面的断言会假绿")
        guard let block = braceBlock(after: "private func searchWithSpotlight(", in: code) else {
            return XCTFail("找不到 searchWithSpotlight，下面的断言会假绿")
        }

        XCTAssertTrue(block.contains("provider.search(parsed.keywords, extensions: parsed.extensions"),
                      "整台 Mac 那一路要按「只给关键词与格式」调 Spotlight")
        XCTAssertFalse(block.contains("folders"),
                       "★ 整台 Mac 分支不许读 folders：残留的旧文件夹会把 searchScopes 缩小，界面写着全盘却只搜几个目录")
    }

    private var sourceRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    private func codeOnly(_ source: String) -> String {
        source.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
    }

    private func braceBlock(after marker: String, in text: String) -> String? {
        guard let markerRange = text.range(of: marker),
              let open = text.range(of: "{", range: markerRange.upperBound..<text.endIndex) else { return nil }
        var depth = 0
        var index = open.lowerBound
        while index < text.endIndex {
            switch text[index] {
            case "{": depth += 1
            case "}":
                depth -= 1
                if depth == 0 { return String(text[open.lowerBound...index]) }
            default: break
            }
            index = text.index(after: index)
        }
        return nil
    }
}
