import XCTest
@testable import FlashFindCore

/// 远程来源的「打开」规矩（用户 2026-12-01 定案，原话）：
/// 「所有连接的远程路径搜索思路都是远程服务器端负责搜索，本地负责识别远程搜索的路径
///   并匹配本地挂载的文件路径，如本地未挂载则通过浏览器打开远程端文件」。
///
/// 所以这里锁两件事，缺一条就是违反了那条设计：
/// 1. 有同站点挂载 → 打开的是**本机挂载点下的文件**；
/// 2. 没有挂载 → 退回**远端网页地址**（不是报错、不是自动挂载）。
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

    /// 有挂载：解析成本机文件（**不**用浏览器）。
    func testMountedFileWins() throws {
        let mount = try XCTUnwrap(WebDAVMountCandidate.parse(origin: "https://nas.example.com/dav/",
                                                             mountPath: "/tmp/ff-dav-mount"))
        // verify: false —— 只验语义映射，不去碰可能不存在的路径。
        let target = try NASResultOpening.target(for: row(), vendor: .openlist, origin: origin, locator: locator(),
                                                 smbMounts: [], webDAVMounts: [mount], verify: false)
        guard case .mountedFile(let url) = target else {
            return XCTFail("有挂载时必须解析成本机路径，实际是 \(target)")
        }
        XCTAssertEqual(url.path, "/tmp/ff-dav-mount/A0001/1.电影")
    }

    /// 没挂载：退回网页地址（浏览器打开远端文件）。
    func testNoMountFallsBackToBrowserURL() throws {
        let target = try NASResultOpening.target(for: row(), vendor: .openlist, origin: origin, locator: locator(),
                                                 smbMounts: [], webDAVMounts: [], verify: false)
        guard case .webURL(let url) = target else {
            return XCTFail("没挂载时必须退回网页地址，实际是 \(target)")
        }
        XCTAssertEqual(url.path, path, "URL 里的中文路径会被百分号编码，比 path 才不会被编码差异绊住")
    }

    /// 有多个匿名根挂载时**不许猜**：候选不唯一就退回网页。
    ///
    /// 说明：`WebDAVMountCandidate.matching` 允许「来源域名与挂载地址不同」
    /// （OpenList 常挂在反代域名下），所以**唯一**的匿名根挂载会被认领；
    /// 但一旦有两台机器的匿名挂载同时挂着，认错就是打开另一台设备上的同名文件 ——
    /// 这时必须回退网页。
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
