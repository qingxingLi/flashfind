import XCTest
@testable import FlashFindCore

final class LocalReadScopeTests: XCTestCase {

    private let home = "/Users/me"
    private let work = URL(fileURLWithPath: "/Users/me/工作")
    private let archive = URL(fileURLWithPath: "/Users/me/归档")


    func testWholeMacAllowsAnything() {
        XCTAssertTrue(LocalReadScope.allows(absolutePath: "/Users/me/客户资料/合同.pdf",
                                            mode: .spotlight,
                                            folders: [work]))
        XCTAssertTrue(LocalReadScope.allows(absolutePath: "/etc/hosts",
                                            mode: .spotlight,
                                            folders: []))
    }

    func testPathInsideSelectedFolderIsAllowed() {
        XCTAssertTrue(LocalReadScope.allows(absolutePath: "/Users/me/工作/2026/报告.pdf",
                                            mode: .selectedFolders,
                                            folders: [work]))
    }

    func testSelectedFolderItselfIsAllowed() {
        XCTAssertTrue(LocalReadScope.allows(absolutePath: "/Users/me/工作",
                                            mode: .selectedFolders,
                                            folders: [work]))
    }

    func testPathOutsideSelectedFoldersIsRejected() {
        XCTAssertFalse(LocalReadScope.allows(absolutePath: "/Users/me/客户资料/合同.pdf",
                                             mode: .selectedFolders,
                                             folders: [work]))
        XCTAssertTrue(LocalReadScope.allows(absolutePath: "/Users/me/归档/2025/x.pdf",
                                            mode: .selectedFolders,
                                            folders: [work, archive]))
        XCTAssertFalse(LocalReadScope.allows(absolutePath: "/Users/me/桌面/x.pdf",
                                             mode: .selectedFolders,
                                             folders: [work, archive]))
    }

    func testSiblingSharingThePrefixIsRejected() {
        XCTAssertFalse(LocalReadScope.allows(absolutePath: "/Users/me/工作备份/旧报告.pdf",
                                             mode: .selectedFolders,
                                             folders: [work]))
        XCTAssertTrue(LocalReadScope.allows(absolutePath: "/Users/me/工作备份/旧报告.pdf",
                                            mode: .selectedFolders,
                                            folders: [URL(fileURLWithPath: "/Users/me/工作备份")]))
    }

    func testEmptyFolderListRejectsEverything() {
        XCTAssertFalse(LocalReadScope.allows(absolutePath: "\(home)/工作/x.pdf",
                                             mode: .selectedFolders,
                                             folders: []))
    }

    func testDotDotIsNormalisedBeforeComparison() {
        XCTAssertFalse(LocalReadScope.allows(absolutePath: "/Users/me/工作/../客户资料/a.pdf",
                                             mode: .selectedFolders,
                                             folders: [work]))
        XCTAssertTrue(LocalReadScope.allows(absolutePath: "/Users/me/归档/../工作/a.pdf",
                                            mode: .selectedFolders,
                                            folders: [work]))
    }

    func testSymbolicLinkEscapingTheFolderIsRejected() throws {
        let root = try makeScratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let inside = root.appendingPathComponent("inside")
        let outside = root.appendingPathComponent("outside")
        try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let target = outside.appendingPathComponent("secret.txt")
        try "x".write(to: target, atomically: true, encoding: .utf8)

        let link = inside.appendingPathComponent("escape")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)

        XCTAssertFalse(LocalReadScope.allows(absolutePath: link.appendingPathComponent("secret.txt").path,
                                             mode: .selectedFolders,
                                             folders: [inside]))
    }


    @MainActor
    func testProviderHidesMetadataOfFileOutsideCurrentFolders() async throws {
        let root = try makeScratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let inside = root.appendingPathComponent("inside")
        let outside = root.appendingPathComponent("outside")
        try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let file = outside.appendingPathComponent("旧报告.pdf")
        try "0123456789".write(to: file, atomically: true, encoding: .utf8)

        let provider = LocalSearchProvider()
        provider.mode = .selectedFolders
        provider.folders = [inside]

        let outcome = await provider.metadata(
            canonicalRelativePath: try RelativePath.canonical(file.path))

        XCTAssertEqual(outcome, .notFound)
    }

    @MainActor
    func testProviderStillAnswersInsideCurrentFolders() async throws {
        let root = try makeScratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let inside = root.appendingPathComponent("inside")
        try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
        let file = inside.appendingPathComponent("报告.pdf")
        try "0123456789".write(to: file, atomically: true, encoding: .utf8)

        let provider = LocalSearchProvider()
        provider.mode = .selectedFolders
        provider.folders = [inside]

        let outcome = await provider.metadata(
            canonicalRelativePath: try RelativePath.canonical(file.path))

        guard case .found(let metadata) = outcome else {
            return XCTFail("范围内的文件必须能查出元数据，实际是 \(outcome)")
        }
        XCTAssertEqual(metadata.name, "报告.pdf")
        XCTAssertEqual(metadata.sizeBytes, 10)
    }

    @MainActor
    func testProviderAnswersAnythingUnderWholeMacMode() async throws {
        let root = try makeScratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("随便一个.pdf")
        try "abc".write(to: file, atomically: true, encoding: .utf8)

        let provider = LocalSearchProvider()
        provider.mode = .spotlight
        provider.folders = [URL(fileURLWithPath: "/Users/me/工作")]

        let outcome = await provider.metadata(
            canonicalRelativePath: try RelativePath.canonical(file.path))
        guard case .found = outcome else {
            return XCTFail("整台 Mac 模式下不该有任何范围限制，实际是 \(outcome)")
        }
    }


    private func makeScratch() throws -> URL {
        let raw = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("ff-scope-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: raw, withIntermediateDirectories: true)
        return raw.resolvingSymlinksInPath()
    }
}
