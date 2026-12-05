import XCTest
@testable import FlashFindCore

final class NASResultOpeningTests: XCTestCase {
    private var root: URL!
    private let origin = WebOrigin(scheme: "https", host: "files.example.com", port: 443)!
    private let locator = NASLocator(sourceID: "source", host: "files.example.com", shares: ["A0003"],
                                     scopePrefixes: ["/A0003/"], preferredSMBUser: "tester")

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("A0003"), withIntermediateDirectories: true)
        try Data().write(to: root.appendingPathComponent("A0003/报告 100% #1?.pdf"))
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private func row(_ path: String = "/A0003/报告 100% #1?.pdf") -> SearchResult {
        var row = SearchResult(id: "r", name: (path as NSString).lastPathComponent, relativePath: path,
                               sourceID: "source", sourceName: "OpenList", kind: "file", size: nil, localURL: nil)
        var url = URLComponents(); url.scheme = "https"; url.host = "files.example.com"; url.path = path
        row.openTarget = .webURL(url.url!)
        return row
    }
    private func mount(_ endpoint: String = "https://files.example.com/dav/", at path: URL? = nil) throws -> WebDAVMountCandidate {
        try XCTUnwrap(.parse(origin: endpoint, mountPath: (path ?? root).path))
    }
    private func target(_ row: SearchResult, mounts: [WebDAVMountCandidate] = [],
                        smb: [SMBMountCandidate] = [], vendor: NASSourceConfig.Vendor = .openlist) throws -> SearchOpenTarget {
        try NASResultOpening.target(for: row, vendor: vendor, origin: origin, locator: locator,
                                    smbMounts: smb, webDAVMounts: mounts)
    }

    func testOpenListPrefersExactWebDAVMountIncludingSpecialCharacters() throws {
        let result = row()
        XCTAssertEqual(try target(result, mounts: [mount()]),
                       .mountedFile(root.appendingPathComponent(String(result.path.dropFirst())).resolvingSymlinksInPath()))
    }
    func testNoMountAndUnmountAfterSearchFallBackToWeb() throws {
        var result = row()
        result.localURL = root.appendingPathComponent("stale.pdf")
        XCTAssertEqual(try target(result), result.openTarget, "不能相信搜索时缓存的本地路径")
    }
    func testMissingLocalFileFallsBackToWeb() throws {
        let result = row("/A0003/missing.pdf")
        XCTAssertEqual(try target(result, mounts: [mount()]), result.openTarget)
    }
    func testHostPortSchemeAndDAVPathMustAllMatch() throws {

        for endpoint in ["https://files.example.com:8443/dav/", "http://files.example.com/dav/",
                         "https://files.example.com/other/", "https://files.example.com/davX/"] {
            let result = row()
            XCTAssertEqual(try target(result, mounts: [mount(endpoint)]), result.openTarget, endpoint)
        }
    }

    func testOpenListFindsTheOnlyDAVOnAnotherHost() throws {
        let result = row()
        let only = try mount("https://192.168.0.9/dav/")
        XCTAssertEqual(try target(result, mounts: [only]),
                       .mountedFile(root.appendingPathComponent(String(result.path.dropFirst())).resolvingSymlinksInPath()))
    }

    func testOpenListRefusesWhenTwoDAVCandidatesAreEquallyLikely() throws {
        let result = row()
        let first = try mount("https://192.168.0.9/dav/")
        let second = try mount("https://192.168.0.10/dav/")
        XCTAssertEqual(try target(result, mounts: [first, second]), result.openTarget)
    }

    func testOpenListPrefersTheMountWithTheSameAccount() throws {
        let result = row()
        let mine = try mount("https://tester@192.168.0.9/dav/")
        let other = try mount("https://someone@192.168.0.10/dav/")
        XCTAssertEqual(try target(result, mounts: [mine, other]),
                       .mountedFile(root.appendingPathComponent(String(result.path.dropFirst())).resolvingSymlinksInPath()))
        XCTAssertEqual(try target(result, mounts: [other]), result.openTarget,
                       "只有一个候选但账号不是本来源的 ⇒ 不能认")
    }

    private func fnosRoot() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url.appendingPathComponent("文档"), withIntermediateDirectories: true)
        try Data().write(to: url.appendingPathComponent("文档/报告.pdf"))
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func fnosRow(share: String = "李青宇") throws -> SearchResult {
        var row = SearchResult(id: "fnos", name: "报告.pdf", relativePath: "/vol1/1000/文档/报告.pdf",
                               sourceID: "fnos", sourceName: "飞牛 fnOS", kind: "file", size: nil, localURL: nil)
        var components = URLComponents()
        components.scheme = "smb"; components.host = "fn.example.net"
        components.path = "/" + share + "/文档/报告.pdf"
        row.openTarget = .smbLocation(try XCTUnwrap(components.url))
        return row
    }

    private func fnosLocator(host: String = "fn.example.net") -> NASLocator {
        NASLocator(sourceID: "fnos", host: host, shares: ["vol1"], scopePrefixes: ["/vol1/1000/"],
                   preferredSMBUser: "admin1")
    }

    private func smb(_ host: String = "10.20.30.96", _ share: String = "李青宇",
                     user: String = "admin1", at root: URL) throws -> SMBMountCandidate {
        try XCTUnwrap(SMBMountCandidate.parse(origin: "//\(user)@\(host)/\(share)", mountPath: root.path))
    }

    func testFnOSOpensTheShareMountedUnderAnotherHost() throws {
        let mountRoot = try fnosRoot()
        let mounted = try smb(at: mountRoot)
        let target = try NASResultOpening.target(for: try fnosRow(), vendor: .fnos, origin: origin,
                                                 locator: fnosLocator(), smbMounts: [mounted], webDAVMounts: [])
        XCTAssertEqual(target, .mountedFile(mountRoot.appendingPathComponent("文档/报告.pdf").resolvingSymlinksInPath()),
                       "来源填域名、Finder 用局域网 IP 挂着同账号同共享 ⇒ 必须本地打开")
    }

    func testFnOSOpensTheOnlyMountWithThatShareWhenTheAccountIsUnknown() throws {
        let mountRoot = try fnosRoot()
        let mounted = try smb("10.60.70.2", "李青宇", user: "nasuser", at: mountRoot)
        var locator = fnosLocator()
        locator = NASLocator(sourceID: "fnos", host: locator.host, shares: locator.shares,
                             scopePrefixes: locator.scopePrefixes, preferredSMBUser: nil)
        let target = try NASResultOpening.target(for: try fnosRow(), vendor: .fnos, origin: origin,
                                                 locator: locator, smbMounts: [mounted], webDAVMounts: [])
        XCTAssertEqual(target, .mountedFile(mountRoot.appendingPathComponent("文档/报告.pdf").resolvingSymlinksInPath()),
                       "★ 账号不知道、共享名只挂在一台主机上 ⇒ 就地打开（旧判定这里开登录网页）")
    }

    func testFnOSDoesNotGuessWhenTheShareDiffers() throws {
        let mountRoot = try fnosRoot()
        let otherShare = try smb("10.20.30.96", "部门文档", at: mountRoot.appendingPathComponent("文档"))
        let target = try NASResultOpening.target(for: try fnosRow(), vendor: .fnos, origin: origin,
                                                 locator: fnosLocator(), smbMounts: [otherShare], webDAVMounts: [])
        XCTAssertEqual(target, try fnosRow().openTarget, "共享名对不上时不许猜，仍回网页出口")
    }

    func testFnOSRefusesTwoHostsWithTheSameShareName() throws {
        let mountRoot = try fnosRoot()
        let a = try smb("10.60.70.2", "李青宇", user: "nasuser", at: mountRoot)
        let b = try smb("10.60.70.9", "李青宇", user: "nasuser", at: mountRoot)
        let target = try NASResultOpening.target(for: try fnosRow(), vendor: .fnos, origin: origin,
                                                 locator: fnosLocator(), smbMounts: [a, b], webDAVMounts: [])
        XCTAssertEqual(target, try fnosRow().openTarget)
    }

    private func mountedShareFixture(_ share: String = "共享文档",
                                     host: String = "10.60.70.2") throws -> (root: URL, mount: SMBMountCandidate) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try Data().write(to: url.appendingPathComponent("报告.pdf"))
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let candidate = try XCTUnwrap(
            SMBMountCandidate.parse(origin: "//nasuser@\(host)/\(share)", mountPath: url.path))
        return (url, candidate)
    }

    private func fnosWebRow(_ path: String = "/vol1/1000/共享文档/报告.pdf") throws -> SearchResult {
        var row = SearchResult(id: "fnos-web", name: "报告.pdf", relativePath: path,
                               sourceID: "fnos", sourceName: "飞牛 fnOS", kind: "file",
                               size: nil, localURL: nil)
        var components = URLComponents()
        components.scheme = "https"; components.host = "fn.example.net"; components.path = "/"
        row.openTarget = .webURL(try XCTUnwrap(components.url))
        return row
    }

    func testFnOSUsesTheMountedShareNameWhenTheDeviceShareTableMissesIt() throws {
        let fixture = try mountedShareFixture()
        let target = try NASResultOpening.target(
            for: try fnosWebRow(), vendor: .fnos, origin: origin, locator: fnosLocator(),
            smbMounts: [fixture.mount], webDAVMounts: [])
        XCTAssertEqual(target, .mountedFile(fixture.root.appendingPathComponent("报告.pdf").resolvingSymlinksInPath()),
                       "★ 设备共享表没覆盖 ⇒ 用本机挂载的共享名认（旧判定这里开登录网页）")
    }

    func testFnOSSegmentFallbackRefusesTwoMountsWithTheSameName() throws {
        let a = try mountedShareFixture(host: "10.60.70.2")
        let b = try mountedShareFixture(host: "10.60.70.9")
        let target = try NASResultOpening.target(
            for: try fnosWebRow(), vendor: .fnos, origin: origin, locator: fnosLocator(),
            smbMounts: [a.mount, b.mount], webDAVMounts: [])
        XCTAssertEqual(target, try fnosWebRow().openTarget, "同名挂两处 ⇒ 不猜")
    }

    func testFnOSSegmentFallbackRequiresTheFileToExist() throws {
        let fixture = try mountedShareFixture()
        try FileManager.default.removeItem(at: fixture.root.appendingPathComponent("报告.pdf"))
        let target = try NASResultOpening.target(
            for: try fnosWebRow(), vendor: .fnos, origin: origin, locator: fnosLocator(),
            smbMounts: [fixture.mount], webDAVMounts: [])
        XCTAssertEqual(target, try fnosWebRow().openTarget, "文件不在那儿 ⇔ 不是这个共享")
    }

    func testFnOSSegmentFallbackIgnoresUnrelatedMountNames() throws {
        let fixture = try mountedShareFixture("别的共享")
        let target = try NASResultOpening.target(
            for: try fnosWebRow(), vendor: .fnos, origin: origin, locator: fnosLocator(),
            smbMounts: [fixture.mount], webDAVMounts: [])
        XCTAssertEqual(target, try fnosWebRow().openTarget)
    }

    func testOpenListNeverUsesSameHostSMBMount() throws {
        let smb = try XCTUnwrap(SMBMountCandidate.parse(origin: "//files.example.com/A0003",
                                                       mountPath: root.appendingPathComponent("A0003").path))
        let result = row()
        XCTAssertEqual(try target(result, smb: [smb]), result.openTarget)
    }
    func testSubdirectoryMountMapsOnlyItsOwnLogicalDirectory() throws {
        let result = row()
        let sub = try mount("https://files.example.com/dav/A0003/", at: root.appendingPathComponent("A0003"))
        guard case .mountedFile = try target(result, mounts: [sub]) else { return XCTFail("子目录挂载没有被匹配") }
        let sibling = try mount("https://files.example.com/dav/A00030/", at: root.appendingPathComponent("A0003"))
        XCTAssertEqual(try target(result, mounts: [sibling]), result.openTarget)
        let directory = row("/A0003")
        XCTAssertEqual(try target(directory, mounts: [sub]), .mountedFile(root.appendingPathComponent("A0003").resolvingSymlinksInPath()))
    }
    func testWrongSourceOutOfScopeAndTraversalAreRejectedBeforeIO() throws {
        var wrongSource = row(); wrongSource.sourceID = "another"
        XCTAssertThrowsError(try target(wrongSource, mounts: [mount()]))
        for path in ["/A00030/file", "/A0003/../secret", "/A0003/./file", "/A0003//file"] {
            XCTAssertThrowsError(try target(row(path), mounts: [mount()]), path)
        }
    }
    func testSymlinkOutsideMountFallsBackToWeb() throws {
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("A0003/escape"),
                                                   withDestinationURL: root.deletingLastPathComponent())
        let result = row("/A0003/escape")
        XCTAssertEqual(try target(result, mounts: [mount()]), result.openTarget)
    }
    func testInvalidWebFallbackCannotBeUsedToReachLocalFile() throws {
        var result = row(); result.openTarget = .webURL(URL(string: "https://other.example.com/A0003/file")!)
        XCTAssertThrowsError(try target(result, mounts: [mount()]))
    }

    func testDomainSourceFindsMountBySameAccountOnAnotherHost() throws {
        let mountRoot = root.appendingPathComponent("A0003")
        let mount = try XCTUnwrap(SMBMountCandidate.parse(origin: "//tester@192.0.2.96/A0003",
                                                          mountPath: mountRoot.path))
        let result = row()
        guard case .mountedFile(let url) = try target(result, smb: [mount], vendor: .synology) else {
            return XCTFail("★ 域名来源 + 同账号的本机挂载就是同一台设备，必须本地打开（旧实现这里开浏览器）")
        }
        XCTAssertEqual(url.lastPathComponent, "报告 100% #1?.pdf")

        guard case .mountedFile = try NASResultOpening.unverifiedFallbackTarget(
            for: result, vendor: .synology, origin: origin, locator: locator,
            smbMounts: [mount], webDAVMounts: []) else {
            return XCTFail("兜底也要按同一规则认挂载")
        }
    }

    func testAnotherAccountOnTheSameShareIsNotThisSource() throws {
        let mount = try XCTUnwrap(SMBMountCandidate.parse(origin: "//someone-else@192.0.2.96/A0003",
                                                          mountPath: root.appendingPathComponent("A0003").path))
        let result = row()
        guard case .webURL = try target(result, smb: [mount], vendor: .synology) else {
            return XCTFail("账号不同 ⇒ 认不出是不是同一台，宁可开网页")
        }
    }

    func testSynologyDomainSourceOpensAmountWithoutAUserSegment() throws {
        let share = "公司共享文档"
        let mountParent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let mountRoot = mountParent.appendingPathComponent(share)
        try FileManager.default.createDirectory(at: mountRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: mountParent) }
        let file = "示例文档.pdf"
        try Data().write(to: mountRoot.appendingPathComponent(file))

        let encoded = try XCTUnwrap(share.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed))
        let mount = try XCTUnwrap(SMBMountCandidate.parse(origin: "//10.20.30.88/" + encoded,
                                                          mountPath: mountRoot.path))
        XCTAssertNil(mount.username, "前提：这条挂载的 origin 里没有 user 段（macOS 把凭据放在钥匙串）")

        var result = SearchResult(id: "r", name: file, relativePath: "/\(share)/\(file)",
                                  sourceID: "source", sourceName: "公司NAS", kind: "file",
                                  size: nil, localURL: nil)
        var smb = URLComponents()
        smb.scheme = "smb"; smb.host = "10.20.30.88"; smb.path = "/\(share)/\(file)"
        result.openTarget = .smbLocation(try XCTUnwrap(smb.url))

        let domainLocator = NASLocator(sourceID: "source", host: "nas.example.net",
                                       shares: [share], scopePrefixes: ["/\(share)/"],
                                       preferredSMBUser: "李青宇")
        guard case .mountedFile(let url) = try NASResultOpening.target(
            for: result, vendor: .synology, origin: origin, locator: domainLocator,
            smbMounts: [mount], webDAVMounts: []) else {
            return XCTFail("★ 缺证据不是反证据：没有账号段的挂载要按唯一共享名认（旧实现开网页）")
        }
        XCTAssertEqual(url.lastPathComponent, file)
    }

    func testSameAccountOnTwoHostsFallsBackToWebInsteadOfGuessing() throws {
        let mountRoot = root.appendingPathComponent("A0003")
        let first = try XCTUnwrap(SMBMountCandidate.parse(origin: "//tester@192.0.2.96/A0003",
                                                          mountPath: mountRoot.path))
        let second = try XCTUnwrap(SMBMountCandidate.parse(origin: "//tester@192.0.2.97/A0003",
                                                           mountPath: mountRoot.path))
        let result = row()
        guard case .webURL = try target(result, smb: [first, second], vendor: .synology) else {
            return XCTFail("两台的账号和共享名都一样时，猜错就打开另一台的同名文件——必须退回网页")
        }
    }

    func testExactHostStillWinsEvenWhenTheAccountDiffers() throws {
        let mount = try XCTUnwrap(SMBMountCandidate.parse(origin: "//other-user@files.example.com/A0003",
                                                          mountPath: root.appendingPathComponent("A0003").path))
        guard case .mountedFile = try target(row(), smb: [mount], vendor: .synology) else {
            return XCTFail("主机名相等就已经是同一台，不该再要求账号也相等")
        }
    }

    func testSynologyUsesExactShareAndFallsBackWithoutMounting() throws {
        let result = row()
        let correct = try XCTUnwrap(SMBMountCandidate.parse(origin: "//files.example.com/A0003",
                                                           mountPath: root.appendingPathComponent("A0003").path))
        guard case .mountedFile = try target(result, smb: [correct], vendor: .synology) else {
            return XCTFail("群晖已挂载时应本地打开")
        }
        let wrong = try XCTUnwrap(SMBMountCandidate.parse(origin: "//files.example.com/other",
                                                         mountPath: root.appendingPathComponent("A0003").path))
        guard case .webURL(let url) = try target(result, smb: [wrong], vendor: .synology) else {
            return XCTFail("未匹配共享时应网页打开")
        }
        XCTAssertTrue(origin.admits(url)); XCTAssertNil(url.user); XCTAssertNil(url.password)
        let query = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(query.first(where: { $0.name == "launchApp" })?.value, "SYNO.SDS.App.FileStation3.Instance")
        let param = try XCTUnwrap(query.first(where: { $0.name == "launchParam" })?.value)
        XCTAssertEqual(String(param.dropFirst("openfile=".count)).removingPercentEncoding, result.path)
    }

    func testUnverifiedFallbackKeepsMountedPathWithoutTouchingFiles() throws {
        let missingRoot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let mount = try XCTUnwrap(SMBMountCandidate.parse(origin: "//files.example.com/A0003",
                                                         mountPath: missingRoot.path))
        let result = row("/A0003/missing.pdf")

        guard case .webURL = try target(result, smb: [mount], vendor: .synology) else {
            return XCTFail("文件不存在时必须退回网页，不能给一条打不开的本地路径")
        }

        XCTAssertEqual(try NASResultOpening.unverifiedFallbackTarget(
            for: result, vendor: .synology, origin: origin, locator: locator,
            smbMounts: [mount], webDAVMounts: []),
                       .mountedFile(missingRoot.appendingPathComponent("missing.pdf")))
    }

    func testTimeoutKeepsTheMountedPathInsteadOfOpeningBrowser() async throws {
        let mountRoot = root.appendingPathComponent("A0003")
        let mount = try XCTUnwrap(SMBMountCandidate.parse(origin: "//files.example.com/A0003",
                                                          mountPath: mountRoot.path))

        let result = row("/A0003/missing.pdf")
        let fallback = try NASResultOpening.unverifiedFallbackTarget(
            for: result, vendor: .synology, origin: origin, locator: locator,
            smbMounts: [mount], webDAVMounts: [])
        guard case .mountedFile = fallback else { return XCTFail("免核验应命中已挂载的共享") }
        let release = DispatchSemaphore(value: 0)
        let started = Date()
        let actual = try await NASResultOpening.checkMounts(fallback: fallback, timeout: 0.05) {
            release.wait()
            return result.openTarget
        }
        XCTAssertEqual(actual, fallback, "超时后必须用挂载路径，不能换成浏览器")
        XCTAssertLessThan(Date().timeIntervalSince(started), 1)
        release.signal()
    }

    func testUnverifiedFallbackStillRejectsWrongShareAndTraversal() throws {
        let wrong = try XCTUnwrap(SMBMountCandidate.parse(origin: "//files.example.com/other",
                                                          mountPath: "/tmp/other"))

        guard case .webURL = try NASResultOpening.unverifiedFallbackTarget(
            for: row(), vendor: .synology, origin: origin, locator: locator,
            smbMounts: [wrong], webDAVMounts: []) else {
            return XCTFail("共享名不符时不得当成挂载")
        }

        let foreign = try XCTUnwrap(SMBMountCandidate.parse(origin: "//someone-else@other.example.com/A0003",
                                                            mountPath: root.appendingPathComponent("A0003").path))
        guard case .webURL = try NASResultOpening.unverifiedFallbackTarget(
            for: row(), vendor: .synology, origin: origin, locator: locator,
            smbMounts: [foreign], webDAVMounts: []) else {
            return XCTFail("主机不符且挂着别人的账号时，不得当成挂载")
        }
        for path in ["/A0003/../secret", "/A0003/./file", "/A0003//file"] {
            XCTAssertThrowsError(try NASResultOpening.unverifiedFallbackTarget(
                for: row(path), vendor: .synology, origin: origin, locator: locator,
                smbMounts: [wrong], webDAVMounts: []), path)
        }
    }

    func testPreferredOpenTargetUsesUnverifiedFallback() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("Sources/FlashFindCore/NASResultOpening.swift"),
                                encoding: .utf8)
        let code = source.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
        let start = try XCTUnwrap(code.range(of: "func preferredOpenTarget"))
        let tail = code[start.lowerBound...]

        let end = try XCTUnwrap(tail.range(of: "checkMounts(fallback:"))
        let region = tail[..<end.lowerBound]
        XCTAssertTrue(region.contains("unverifiedFallbackTarget"),
                      "兜底目标必须用 unverifiedFallbackTarget；改回完整核验会让「已挂载但核验超时」重新变成开浏览器")
    }

    func testFnOSOpeningChainAsksTheLocalMountsFirst() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

        let source = try String(contentsOf: root.appendingPathComponent("Sources/FlashFindCore/NASSearchProvider+Opening.swift"),
                                encoding: .utf8)
        let code = source.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
        let start = try XCTUnwrap(code.range(of: "func verifiedOpenTarget"))
        let tail = code[start.lowerBound...]

        let end = try XCTUnwrap(tail.range(of: "SMBReachabilityProbe.isReachable"))
        XCTAssertTrue(tail[..<end.lowerBound].contains("localMountedTarget"),
                      "飞牛要先认本机已有的挂载；删掉它就回到「照着域名再挂一次/开浏览器」")
    }

    func testWebDAVParserRemovesCredentialsAndRejectsNonWebEndpoints() throws {
        let parsed = try mount("https://user:secret@files.example.com/dav/")
        XCTAssertNil(parsed.endpoint.user); XCTAssertNil(parsed.endpoint.password)
        XCTAssertEqual(parsed.username, "user", "账号要留下（口令不留）：认亲的第二档证据")
        XCTAssertNil(WebDAVMountCandidate.parse(origin: "smb://files.example.com/dav", mountPath: root.path))
        XCTAssertNil(WebDAVMountCandidate.parse(origin: "https://files.example.com/dav?token=secret", mountPath: root.path))
        XCTAssertNil(WebDAVMountCandidate.parse(origin: "https://files.example.com/dav", mountPath: "/"))
    }

    func testSlowMountReturnsWebBeforeBlockedFilesystemCallCompletes() async throws {
        let fallback = row().openTarget
        let release = DispatchSemaphore(value: 0)
        let finished = expectation(description: "迟到的本地核验正常收尾")
        let started = Date()
        let actual = try await NASResultOpening.checkMounts(fallback: fallback, timeout: 0.05) {
            release.wait()
            finished.fulfill()
            return .mountedFile(URL(fileURLWithPath: "/late"))
        }
        XCTAssertEqual(actual, fallback)
        XCTAssertLessThan(Date().timeIntervalSince(started), 1)
        release.signal()
        await fulfillment(of: [finished], timeout: 1)
    }

    func testResponsiveMountReturnsLocalAndErrorsArePreserved() async throws {
        let fallback = row().openTarget
        let local = SearchOpenTarget.mountedFile(root)
        let actual = try await NASResultOpening.checkMounts(fallback: fallback) { local }
        XCTAssertEqual(actual, local)
        do {
            _ = try await NASResultOpening.checkMounts(fallback: fallback) { throw FlashFindError.message("invalid") }
            XCTFail("校验错误不应被当成网页回退")
        } catch { XCTAssertEqual(error.localizedDescription, "invalid") }
    }

    func testLiveMountedWebDAVWhenConfigured() throws {
        let env = ProcessInfo.processInfo.environment
        guard let host = env["FLASHFIND_OPEN_MOUNT_HOST"], let logical = env["FLASHFIND_OPEN_MOUNT_PATH"],
              let expected = env["FLASHFIND_OPEN_MOUNT_EXPECTED"] else {
            throw XCTSkip("需要显式指定本机真实 WebDAV 挂载，不读取正式来源配置")
        }
        let origin = try XCTUnwrap(WebOrigin(scheme: "https", host: host, port: 443))
        let locator = NASLocator(sourceID: "live", host: host, shares: [], scopePrefixes: [logical + "/"], preferredSMBUser: nil)
        var row = SearchResult(id: "live", name: logical, relativePath: logical, sourceID: "live",
                               sourceName: "live", kind: "directory", size: nil, localURL: nil)
        var url = URLComponents(); url.scheme = "https"; url.host = host; url.path = logical
        row.openTarget = .webURL(try XCTUnwrap(url.url))
        let mounted = try NASResultOpening.target(for: row, vendor: .openlist, origin: origin, locator: locator,
                                                  smbMounts: [], webDAVMounts: WebDAVMountCandidate.discover())
        XCTAssertEqual(mounted, .mountedFile(URL(fileURLWithPath: expected).resolvingSymlinksInPath()))
        XCTAssertEqual(try NASResultOpening.target(for: row, vendor: .openlist, origin: origin, locator: locator,
                                                   smbMounts: [], webDAVMounts: []), row.openTarget)
    }
}
