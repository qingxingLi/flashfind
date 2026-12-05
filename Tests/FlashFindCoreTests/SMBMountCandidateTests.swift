import XCTest
@testable import FlashFindCore

final class SMBMountCandidateTests: XCTestCase {

    private func candidate(host: String = "nas.example", share: String = "team") -> SMBMountCandidate {
        let parsed = SMBMountCandidate.parse(origin: "//alice@\(host)/\(share)", mountPath: "/Volumes/\(share)")
        return try! XCTUnwrap(parsed, "样例挂载记录应能解析")
    }

    func testMatchesSameHostAndShare() {
        XCTAssertTrue(candidate().matches(smbEndpoint: "smb://nas.example/team"))
    }

    func testHostComparisonIgnoresCase() {
        XCTAssertTrue(candidate(host: "NAS.Example").matches(smbEndpoint: "smb://nas.example/team"))
    }

    func testMatchesPercentEncodedChineseShareName() {
        let cn = candidate(share: "示例共享")
        XCTAssertTrue(cn.matches(smbEndpoint: "smb://nas.example/示例共享"))
        XCTAssertTrue(cn.matches(smbEndpoint: "smb://nas.example/%E7%A4%BA%E4%BE%8B%E5%85%B1%E4%BA%AB"))
    }

    func testEndpointWithCredentialNeverMatches() {
        XCTAssertFalse(candidate().matches(smbEndpoint: "smb://alice@nas.example/team"))
        XCTAssertFalse(candidate().matches(smbEndpoint: "smb://alice:pw@nas.example/team"))
    }

    func testRejectsNonSMBScheme() {
        XCTAssertFalse(candidate().matches(smbEndpoint: "https://nas.example/team"))
        XCTAssertFalse(candidate().matches(smbEndpoint: "afp://nas.example/team"))
    }

    func testDifferentHostOrShareNeverMatches() {
        XCTAssertFalse(candidate().matches(smbEndpoint: "smb://other.example/team"))
        XCTAssertFalse(candidate().matches(smbEndpoint: "smb://nas.example/other"))
    }

    func testAFPMountCountsAsConnectedShare() throws {
        let afp = try XCTUnwrap(SMBMountCandidate.candidate(origin: "//admin1@10.20.30.96/李青宇",
                                                           mountPath: "/Volumes/李青宇",
                                                           fileSystem: "afpfs"))
        XCTAssertEqual(afp.host, "10.20.30.96")
        XCTAssertEqual(afp.shareName, "李青宇")
        XCTAssertEqual(afp.username, "admin1")
        XCTAssertEqual(afp.mountRoot.path, "/Volumes/李青宇")
        XCTAssertNotNil(SMBMountCandidate.candidate(origin: "//alice@nas.example/team",
                                                    mountPath: "/Volumes/team", fileSystem: "smbfs"))
    }

    func testOnlyNetworkShareFilesystemsAreAccepted() {
        for fs in ["apfs", "nfs", "webdav", ""] {
            XCTAssertNil(SMBMountCandidate.candidate(origin: "//alice@nas.example/team",
                                                     mountPath: "/Volumes/team", fileSystem: fs),
                         "不该把 \(fs.isEmpty ? "空类型" : fs) 当成已连接的共享")
        }
    }

    func testEndpointWithoutShareDoesNotMatch() {
        XCTAssertFalse(candidate().matches(smbEndpoint: "smb://nas.example"))
        XCTAssertFalse(candidate().matches(smbEndpoint: "smb://nas.example/"))
    }

    func testEndpointUnderShareStillMatchesTheShare() {
        XCTAssertTrue(candidate().matches(smbEndpoint: "smb://nas.example/team/2026"))
    }

    func testMalformedEndpointDoesNotMatch() {
        XCTAssertFalse(candidate().matches(smbEndpoint: ""))
        XCTAssertFalse(candidate().matches(smbEndpoint: "不是 URL"))
    }

    func testMatchingFallsBackToTheSameAccountOnOneOtherHost() {
        let ip = candidate(host: "10.20.30.96", share: "home")
        let matched = SMBMountCandidate.matching(host: "oec.example.icu", shares: ["home"],
                                                 preferredUser: "ALICE", in: [ip])
        XCTAssertEqual(matched.map(\.mountRoot.path), [ip.mountRoot.path],
                       "★ 账号相同、共享名相同、只落在一台主机 ⇒ 就是这台（旧判定这里返回空 ⇒ 开浏览器）")
    }

    func testMatchingRefusesToGuessWhenTwoHostsShareTheAccount() {
        let a = candidate(host: "10.20.30.96", share: "home")
        let b = candidate(host: "192.168.0.97", share: "home")
        XCTAssertTrue(SMBMountCandidate.matching(host: "oec.example.icu", shares: ["home"],
                                                 preferredUser: "alice", in: [a, b]).isEmpty,
                      "猜错就是打开另一台设备的同名文件，比退回网页糟")
    }

    func testMatchingWithoutAnAccountFallsBackToAnUnambiguousShareName() {
        let ip = candidate(host: "10.60.70.2", share: "共享文档")
        let matched = SMBMountCandidate.matching(host: "nas.example.net", shares: ["共享文档"],
                                                 preferredUser: nil, allowShareNameOnly: true, in: [ip])
        XCTAssertEqual(matched.map(\.mountRoot.path), [ip.mountRoot.path],
                       "★ 同名共享只挂在一台主机上 ⇒ 就是它（旧判定这里返回空 ⇒ 开登录网页）")
        XCTAssertTrue(SMBMountCandidate.matching(host: "nas.example.net", shares: ["共享文档"],
                                                 preferredUser: "  ", allowShareNameOnly: true,
                                                 in: [ip]).count == 1,
                      "空白账号与 nil 同义：都不构成证据")
    }

    func testShareNameOnlyTierIsOffByDefault() {
        let ip = candidate(host: "10.60.70.2", share: "共享文档")
        XCTAssertTrue(SMBMountCandidate.matching(host: "nas.example.net", shares: ["共享文档"],
                                                 preferredUser: nil, in: [ip]).isEmpty,
                      "不显式开口子时，主机对不上就不认（群晖/OpenList 走这条）")
    }

    func testMatchingWithoutAccountEvidenceIgnoresADifferentMountedUser() {
        let ip = candidate(host: "10.60.70.2", share: "共享文档")
        let matched = SMBMountCandidate.matching(host: "nas.example.net", shares: ["共享文档"],
                                                 preferredUser: "admin1", allowShareNameOnly: true, in: [ip])
        XCTAssertEqual(matched.count, 1, "账号不同但共享名唯一 ⇒ 仍认这条挂载")
    }

    func testMatchingWithoutAnAccountStillRefusesTwoHosts() {
        let a = candidate(host: "10.60.70.2", share: "共享文档")
        let b = SMBMountCandidate.parse(origin: "//bob@10.60.70.19/共享文档", mountPath: "/Volumes/共享文档 1")!
        XCTAssertTrue(SMBMountCandidate.matching(host: "nas.example.net", shares: ["共享文档"],
                                                 preferredUser: nil, allowShareNameOnly: true,
                                                 in: [a, b]).isEmpty,
                      "猜错就是打开另一台设备的同名文件，比退回网页糟")
    }

    func testMatchingPrefersExactHostBeforeAccount() {
        let exact = candidate(host: "nas.example", share: "team")
        let other = SMBMountCandidate.parse(origin: "//bob@10.20.30.96/team", mountPath: "/Volumes/team2")!
        let matched = SMBMountCandidate.matching(host: "NAS.example", shares: ["team"],
                                                 preferredUser: "bob", in: [exact, other])
        XCTAssertEqual(matched.map(\.mountRoot.path), [exact.mountRoot.path],
                       "主机对上了就只认主机，不许被账号相同的另一台顶掉")
    }

    private func anonymousMount(host: String = "10.20.30.88",
                                share: String = "公司共享文档") -> SMBMountCandidate {
        let encoded = share.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)!
        return SMBMountCandidate.parse(origin: "//\(host)/\(encoded)",
                                       mountPath: "/Volumes/\(share)")!
    }

    func testOpenCandidatesAcceptsAMountWithoutAUserSegment() {
        let mount = anonymousMount()
        XCTAssertNil(mount.username, "前提：这条挂载的 origin 里没有 user 段")
        let matched = SMBMountCandidate.openCandidates(for: "nas.example.net",
                                                       shares: ["公司共享文档"],
                                                       preferredUser: "李青宇", in: [mount])
        XCTAssertEqual(matched.map(\.mountRoot.path), [mount.mountRoot.path],
                       "★ 缺证据不是反证据：没有账号段的挂载要按唯一共享名认（旧实现这里开网页）")
    }

    func testOpenCandidatesRejectsAMountExplicitlyUsingAnotherAccount() {
        let other = SMBMountCandidate.parse(origin: "//someone-else@10.20.30.88/公司共享文档",
                                            mountPath: "/Volumes/公司共享文档")!
        XCTAssertTrue(SMBMountCandidate.openCandidates(for: "nas.example.net",
                                                       shares: ["公司共享文档"],
                                                       preferredUser: "李青宇", in: [other]).isEmpty,
                      "挂载写着别人的账号 ⇒ 那是另一台设备/另一个账号，宁可退回网页")
    }

    func testOpenCandidatesStillRefusesTwoAnonymousHosts() {
        let a = anonymousMount(host: "10.20.30.88")
        let b = anonymousMount(host: "192.168.0.89")
        XCTAssertTrue(SMBMountCandidate.openCandidates(for: "nas.example.net",
                                                       shares: ["公司共享文档"],
                                                       preferredUser: "李青宇", in: [a, b]).isEmpty,
                      "两台都没账号段时更分不清是哪台，猜错就是打开另一台的同名文件")
    }

    func testOpenCandidatesPrefersTheExactHost() {
        let exact = anonymousMount(host: "nas.example.net")
        let anonymous = anonymousMount(host: "10.20.30.88")
        let matched = SMBMountCandidate.openCandidates(for: "nas.example.net",
                                                       shares: ["公司共享文档"],
                                                       preferredUser: "李青宇", in: [anonymous, exact])
        XCTAssertEqual(matched.map(\.mountRoot.path), [exact.mountRoot.path],
                       "主机精确命中就只认它，不该再拉上同名的另一台")
    }

    func testOpenCandidatesWorksWhenTheSourceHasNoAccountEither() {
        let mount = anonymousMount(host: "10.60.70.2", share: "共享文档")
        XCTAssertEqual(SMBMountCandidate.openCandidates(for: "nas.example.net", shares: ["共享文档"],
                                                        preferredUser: nil, in: [mount]).count, 1)
    }
}
