import XCTest
@testable import FlashFindCore

final class RemoteOpenFallsBackToBrowserTests: XCTestCase {
    private let origin = WebOrigin(scheme: "https", host: "nas.example.com", port: 443)!
    private let path = "/A0001/1.电影"

    private func row() -> SearchResult {
        var row = SearchResult(id: "r1", name: "1.电影", relativePath: path, sourceID: "openlist-1",
                               sourceName: "OpenList", kind: "directory", size: 0, localURL: nil, rank: 2)
        row.openTarget = .webURL(URL(string: "https://nas.example.com" + path)!)
        row.canOpen = true
        return row
    }

    private func locator() -> NASLocator {
        NASLocator(sourceID: "openlist-1", host: "nas.example.com", shares: [], scopePrefixes: ["/"], preferredSMBUser: nil)
    }

    func testMountedFileWins() throws {
        let mount = try XCTUnwrap(WebDAVMountCandidate.parse(origin: "https://nas.example.com/dav/",
                                                             mountPath: "/tmp/ff-dav-mount"))
        let target = try NASResultOpening.target(for: row(), vendor: .openlist, origin: origin, locator: locator(),
                                                 smbMounts: [], webDAVMounts: [mount], verify: false)
        guard case .mountedFile(let url) = target else {
            return XCTFail("有挂载时必须解析成本机路径，实际是 \(target)")
        }
        XCTAssertEqual(url.path, "/tmp/ff-dav-mount/A0001/1.电影")
    }

    func testNoMountFallsBackToBrowserURL() throws {
        let target = try NASResultOpening.target(for: row(), vendor: .openlist, origin: origin, locator: locator(),
                                                 smbMounts: [], webDAVMounts: [], verify: false)
        guard case .webURL(let url) = target else {
            return XCTFail("没挂载时必须退回网页地址，实际是 \(target)")
        }
        XCTAssertEqual(url.path, path, "URL 里的中文路径会被百分号编码，比 path 才不会被编码差异绊住")
    }

    func testAmbiguousAnonymousMountsFallBackToBrowser() throws {
        let a = try XCTUnwrap(WebDAVMountCandidate.parse(origin: "https://other.example.com/dav/",
                                                         mountPath: "/tmp/ff-mount-a"))
        let b = try XCTUnwrap(WebDAVMountCandidate.parse(origin: "https://files.example.com/dav/",
                                                         mountPath: "/tmp/ff-mount-b"))
        let target = try NASResultOpening.target(for: row(), vendor: .openlist, origin: origin, locator: locator(),
                                                 smbMounts: [], webDAVMounts: [a, b], verify: false)
        guard case .webURL = target else {
            return XCTFail("两台设备的匿名挂载都在时不许猜，实际是 \(target)")
        }
    }
}
