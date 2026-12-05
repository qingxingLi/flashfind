import XCTest
@testable import FlashFindCore

@MainActor private final class OpenPathNoopBridge: MyNASBridgeTransport {
    func request(_ command: String, sourceID: String, queryID: String,
                 fields: [String: Any], event: (([String: Any]) -> Void)?) async throws -> [String: Any] {
        throw FlashFindError.message("noop")
    }
}

@MainActor
final class NASResultOpenPathTests: XCTestCase {

    func testResolveDoesNotOpenSameNamedFileInAnotherShare() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let wrong = base.appendingPathComponent("wrong")
        let right = base.appendingPathComponent("right")
        for root in [wrong, right] {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try Data().write(to: root.appendingPathComponent("file.pdf"))
        }
        let config = NASSourceConfig(host: "nas.example.com", port: 5001,
                                     username: "u", scopes: ["/one", "/two"])
        let provider = NASSearchProvider(bridge: OpenPathNoopBridge(), config: config, port: 5001)
        let row = SearchResult(id: "r", name: "file.pdf", relativePath: "/two/file.pdf",
                               sourceID: provider.source.id, sourceName: "NAS", kind: "file", size: nil, localURL: nil)
        let mounts = [try XCTUnwrap(SMBMountCandidate.parse(origin: "//nas.example.com/one", mountPath: wrong.path)),
                      try XCTUnwrap(SMBMountCandidate.parse(origin: "//nas.example.com/two", mountPath: right.path))]
        XCTAssertEqual(try provider.resolve(row, in: mounts).path,
                       right.appendingPathComponent("file.pdf").resolvingSymlinksInPath().path)
    }

    private func locator(_ scopes: [String]) -> NASLocator {
        let config = NASSourceConfig(host: "nas.example.com", port: 5001,
                                     username: "u", scopes: scopes)
        return NASSearchProvider(bridge: OpenPathNoopBridge(), config: config, port: 5001).locatorSnapshot
    }

    func testRelativePathStripsLeadingSlashAfterRoot() {
        XCTAssertEqual(RelativePath.relative("/示例共享/示例资料/a.pdf", under: "/示例共享"),
                       "示例资料/a.pdf")
        XCTAssertEqual(RelativePath.relative("/示例共享/质量手册/第 6.2 版.pdf", under: "/示例共享"),
                       "质量手册/第 6.2 版.pdf")
        XCTAssertEqual(RelativePath.relative("/示例共享", under: "/示例共享"), "")
    }

    func testRealisticResultPathPassesValidation() throws {
        let locator = locator(["/示例共享"])
        let path = "/示例共享/示例资料/供应商质量手册.pdf"
        let root = try XCTUnwrap(locator.owningRoot(path: path))
        XCTAssertEqual(root, "/示例共享")

        let inside = RelativePath.relative(path, under: root)
        XCTAssertFalse(inside.hasPrefix("/"), "切完不能再带前导斜杠，否则 validate 必抛")
        XCTAssertNoThrow(try RelativePath.validate(inside))

        XCTAssertThrowsError(try RelativePath.validate(String(path.dropFirst(root.count))))
    }

    func testRelativePathUsesOwningRootPerShare() throws {
        let locator = locator(["/示例共享", "/docker"])
        let root = try XCTUnwrap(locator.owningRoot(path: "/docker/compose/nginx.yml"))
        XCTAssertEqual(root, "/docker")
        XCTAssertEqual(RelativePath.relative("/docker/compose/nginx.yml", under: root),
                       "compose/nginx.yml")
    }

    func testSiblingShareIsNotMistakenForOwningRoot() {
        let locator = locator(["/示例共享"])
        XCTAssertNil(locator.owningRoot(path: "/示例共享2/a.pdf"))
        XCTAssertFalse(locator.contains(path: "/示例共享2/a.pdf"))
    }

    func testMountResolveAcceptsRelativePathFromLocator() async throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory
            .appendingPathComponent("ff-open-\(UUID().uuidString)", isDirectory: true)
        let share = base.appendingPathComponent("示例共享", isDirectory: true)
        let folder = share.appendingPathComponent("示例资料", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }

        let file = folder.appendingPathComponent("质量手册.pdf")
        try Data("pdf".utf8).write(to: file)

        let locator = locator(["/示例共享"])
        let path = "/示例共享/示例资料/质量手册.pdf"
        let root = try XCTUnwrap(locator.owningRoot(path: path))
        let inside = RelativePath.relative(path, under: root)
        XCTAssertEqual(inside, "示例资料/质量手册.pdf")

        let service = SMBMountService()
        let resolved = try await service.resolve(relativePath: inside, under: share)
        XCTAssertEqual(resolved.resolvingSymlinksInPath().standardizedFileURL.path,
                       file.resolvingSymlinksInPath().standardizedFileURL.path)
    }

    func testResolveInMountsAcceptsMountedFile() async throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory
            .appendingPathComponent("ff-mount-\(UUID().uuidString)", isDirectory: true)
        let shareRoot = base.appendingPathComponent("示例共享", isDirectory: true)
        let folder = shareRoot.appendingPathComponent("质量共享", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }

        let file = folder.appendingPathComponent("手册.pdf")
        try Data("pdf".utf8).write(to: file)

        let config = NASSourceConfig(host: "nas.example.com", port: 5001,
                                     username: "u", scopes: ["/示例共享"])
        let provider = NASSearchProvider(bridge: OpenPathNoopBridge(), config: config, port: 5001)
        let locator = provider.locatorSnapshot
        let row = SearchResult(id: "r1", name: "手册.pdf",
                               relativePath: "/示例共享/质量共享/手册.pdf",
                               sourceID: locator.sourceID, sourceName: "NAS",
                               kind: "file", size: nil, localURL: nil)
        let mount = SMBMountCandidate(id: "m1", host: "nas.example.com", shareName: "示例共享",
                                      mountRoot: shareRoot, username: "u",
                                      safeSMBURL: "smb://nas.example.com/示例共享")
        let resolved = try provider.resolve(row, in: [mount], snapshot: locator)
        XCTAssertEqual(resolved.resolvingSymlinksInPath().standardizedFileURL.path,
                       file.resolvingSymlinksInPath().standardizedFileURL.path)
    }
}
