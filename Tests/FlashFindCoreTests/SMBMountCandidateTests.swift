import XCTest
@testable import FlashFindCore

/// 已挂载共享与来源端点的匹配判定。
///
/// 这条判定原来住在 AppModel 里，而 AppModel 测不了（App 是可执行目标）。
/// 它决定的事很具体：**能不能把这条挂载直接绑到那个来源上**。
/// 判宽了会把别的共享绑上去——用户打开文件时拿到的是另一个目录里的同名文件，
/// 而且不会报错；判窄了则永远「不匹配」，用户只能手动选目录。
final class SMBMountCandidateTests: XCTestCase {

    private func candidate(host: String = "nas.example", share: String = "team") -> SMBMountCandidate {
        let parsed = SMBMountCandidate.parse(origin: "//alice@\(host)/\(share)", mountPath: "/Volumes/\(share)")
        return try! XCTUnwrap(parsed, "样例挂载记录应能解析")
    }

    func testMatchesSameHostAndShare() {
        XCTAssertTrue(candidate().matches(smbEndpoint: "smb://nas.example/team"))
    }

    /// 主机名大小写不敏感：挂载表里和索引服务返回的常常一个大写一个小写。
    func testHostComparisonIgnoresCase() {
        XCTAssertTrue(candidate(host: "NAS.Example").matches(smbEndpoint: "smb://nas.example/team"))
    }

    /// 中文共享名必须匹配得上。
    ///
    /// 群晖、飞牛上的共享名大量是中文；端点里可能是百分号编码，也可能不是，
    /// 两种写法都要落在同一个共享上。
    func testMatchesPercentEncodedChineseShareName() {
        let cn = candidate(share: "示例共享")
        XCTAssertTrue(cn.matches(smbEndpoint: "smb://nas.example/示例共享"))
        XCTAssertTrue(cn.matches(smbEndpoint: "smb://nas.example/%E7%A4%BA%E4%BE%8B%E5%85%B1%E4%BA%AB"))
    }

    /// 端点里带账号的一律不算。
    ///
    /// 「这台机器已挂载的共享」和「别人给的一条带凭据的连接串」是两回事，
    /// 后者不该被当成可绑定的挂载——它根本不在这台机器上。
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

    /// ★ AFP 挂载也算「已连接共享」。
    ///
    /// 真机 bug：群晖 DS124 是早年用 AFP 连的，挂载表里写的是 `afpfs`。
    /// 只认 smbfs 时这台 NAS 能搜到、点开却报「尚未连接共享」——
    /// 而同一份文件在访达里明明打得开。打开用的是挂载后的路径，与协议无关。
    func testAFPMountCountsAsConnectedShare() throws {
        let afp = try XCTUnwrap(SMBMountCandidate.candidate(origin: "//admin1@192.168.0.96/李青宇",
                                                           mountPath: "/Volumes/李青宇",
                                                           fileSystem: "afpfs"))
        XCTAssertEqual(afp.host, "192.168.0.96")
        XCTAssertEqual(afp.shareName, "李青宇")
        XCTAssertEqual(afp.username, "admin1")
        XCTAssertEqual(afp.mountRoot.path, "/Volumes/李青宇")
        XCTAssertNotNil(SMBMountCandidate.candidate(origin: "//alice@nas.example/team",
                                                    mountPath: "/Volumes/team", fileSystem: "smbfs"))
    }

    /// 别的文件系统不是 NAS 共享：本地磁盘、NFS、WebDAV 都不该被认成来源的挂载。
    func testOnlyNetworkShareFilesystemsAreAccepted() {
        for fs in ["apfs", "nfs", "webdav", ""] {
            XCTAssertNil(SMBMountCandidate.candidate(origin: "//alice@nas.example/team",
                                                     mountPath: "/Volumes/team", fileSystem: fs),
                         "不该把 \(fs.isEmpty ? "空类型" : fs) 当成已连接的共享")
        }
    }

    /// 端点**没有共享段**时不算匹配：光有主机说明不了是哪个共享。
    func testEndpointWithoutShareDoesNotMatch() {
        XCTAssertFalse(candidate().matches(smbEndpoint: "smb://nas.example"))
        XCTAssertFalse(candidate().matches(smbEndpoint: "smb://nas.example/"))
    }

    /// 记录下来的既有行为：端点指向共享**下面**的子目录时仍算同一个共享。
    /// 这不是宽判——绑定的是挂载根，子路径由 relativePath 接着走。
    func testEndpointUnderShareStillMatchesTheShare() {
        XCTAssertTrue(candidate().matches(smbEndpoint: "smb://nas.example/team/2026"))
    }

    func testMalformedEndpointDoesNotMatch() {
        XCTAssertFalse(candidate().matches(smbEndpoint: ""))
        XCTAssertFalse(candidate().matches(smbEndpoint: "不是 URL"))
    }

    // MARK: - 来源能用哪几条挂载（`matching`）

    /// ★★ 来源填**域名**、访达里用**局域网 IP** 挂着同名共享且账号相同 ⇒ 认这一条。
    ///
    /// 2026-10-29 真机：`oec.qingxing.icu`（来源）vs `//admin1@192.168.0.96/李青宇`（挂载）。
    /// 域名与 IP 之间没有可靠换算（实测该域名被解析成代理 fake-ip、反向解析 NXDOMAIN），
    /// 只能靠「同一个 NAS 账号」认亲。账号比较不区分大小写。
    func testMatchingFallsBackToTheSameAccountOnOneOtherHost() {
        let ip = candidate(host: "192.168.0.96", share: "home")
        let matched = SMBMountCandidate.matching(host: "oec.example.icu", shares: ["home"],
                                                 preferredUser: "ALICE", in: [ip])
        XCTAssertEqual(matched.map(\.mountRoot.path), [ip.mountRoot.path],
                       "★ 账号相同、共享名相同、只落在一台主机 ⇒ 就是这台（旧判定这里返回空 ⇒ 开浏览器）")
    }

    /// ★ 两台主机账号与共享名都一样 ⇒ 一条都不认，别猜。
    func testMatchingRefusesToGuessWhenTwoHostsShareTheAccount() {
        let a = candidate(host: "192.168.0.96", share: "home")
        let b = candidate(host: "192.168.0.97", share: "home")
        XCTAssertTrue(SMBMountCandidate.matching(host: "oec.example.icu", shares: ["home"],
                                                 preferredUser: "alice", in: [a, b]).isEmpty,
                      "猜错就是打开另一台设备的同名文件，比退回网页糟")
    }

    /// ★★ 账号不知道（飞牛授权码登录）时，按「共享名只挂在一台主机上」认。
    ///
    /// 2026-10-29 真机：`/Volumes/共享文档`（`//liqingxing@192.168.31.2/共享文档`）
    /// 明明可读，闪寻里来源填的是 `fn.qingxing.icu`，双击结果打开的是飞牛
    /// **登录网页**。原因是飞牛的表单账号恒为空串 ⇒ 第二档拿不到证据 ⇒
    /// 直接返回空。这一档只放宽「账号」这一个证据，唯一性判据不动。
    func testMatchingWithoutAnAccountFallsBackToAnUnambiguousShareName() {
        let ip = candidate(host: "192.168.31.2", share: "共享文档")
        let matched = SMBMountCandidate.matching(host: "fn.qingxing.icu", shares: ["共享文档"],
                                                 preferredUser: nil, allowShareNameOnly: true, in: [ip])
        XCTAssertEqual(matched.map(\.mountRoot.path), [ip.mountRoot.path],
                       "★ 同名共享只挂在一台主机上 ⇒ 就是它（旧判定这里返回空 ⇒ 开登录网页）")
        XCTAssertTrue(SMBMountCandidate.matching(host: "fn.qingxing.icu", shares: ["共享文档"],
                                                 preferredUser: "  ", allowShareNameOnly: true,
                                                 in: [ip]).count == 1,
                      "空白账号与 nil 同义：都不构成证据")
    }

    /// ★ 这一档**默认关闭**：群晖 / OpenList 的退路还能用，不该为它们放宽。
    func testShareNameOnlyTierIsOffByDefault() {
        let ip = candidate(host: "192.168.31.2", share: "共享文档")
        XCTAssertTrue(SMBMountCandidate.matching(host: "fn.qingxing.icu", shares: ["共享文档"],
                                                 preferredUser: nil, in: [ip]).isEmpty,
                      "不显式开口子时，主机对不上就不认（群晖/OpenList 走这条）")
    }

    /// 账号**对不上**时也走这一档：SMB 登录名与 NAS 表单账号常常不是同一个。
    func testMatchingWithoutAccountEvidenceIgnoresADifferentMountedUser() {
        let ip = candidate(host: "192.168.31.2", share: "共享文档")
        let matched = SMBMountCandidate.matching(host: "fn.qingxing.icu", shares: ["共享文档"],
                                                 preferredUser: "admin1", allowShareNameOnly: true, in: [ip])
        XCTAssertEqual(matched.count, 1, "账号不同但共享名唯一 ⇒ 仍认这条挂载")
    }

    /// ★ 唯一性判据不动：同名共享挂在两台主机上 ⇒ 一条都不认，别猜。
    func testMatchingWithoutAnAccountStillRefusesTwoHosts() {
        let a = candidate(host: "192.168.31.2", share: "共享文档")
        let b = SMBMountCandidate.parse(origin: "//bob@192.168.31.19/共享文档", mountPath: "/Volumes/共享文档 1")!
        XCTAssertTrue(SMBMountCandidate.matching(host: "fn.qingxing.icu", shares: ["共享文档"],
                                                 preferredUser: nil, allowShareNameOnly: true,
                                                 in: [a, b]).isEmpty,
                      "猜错就是打开另一台设备的同名文件，比退回网页糟")
    }

    /// 主机精确匹配优先，且不受账号影响（多用户挂同一个共享是正常情形）。
    func testMatchingPrefersExactHostBeforeAccount() {
        let exact = candidate(host: "nas.example", share: "team")     // 账号 alice
        let other = SMBMountCandidate.parse(origin: "//bob@192.168.0.96/team", mountPath: "/Volumes/team2")!
        let matched = SMBMountCandidate.matching(host: "NAS.example", shares: ["team"],
                                                 preferredUser: "bob", in: [exact, other])
        XCTAssertEqual(matched.map(\.mountRoot.path), [exact.mountRoot.path],
                       "主机对上了就只认主机，不许被账号相同的另一台顶掉")
    }

    // MARK: - 打开链的三档组合判据（`openCandidates`）

    /// 本机真实挂载的形态：`//192.168.0.88/天一集团共享文件夹`，**没有 user 段**。
    private func anonymousMount(host: String = "192.168.0.88",
                                share: String = "天一集团共享文件夹") -> SMBMountCandidate {
        let encoded = share.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)!
        return SMBMountCandidate.parse(origin: "//\(host)/\(encoded)",
                                       mountPath: "/Volumes/\(share)")!
    }

    /// ★★ 2026-11-03 真机：群晖用 DDNS 域名登录，挂载表里没有账号段 ⇒ 必须认出来走 SMB。
    ///
    /// 现场：来源 `tianyihuaxialu.synology.me`（账号「李青宇」），访达里挂着
    /// `//192.168.0.88/天一集团共享文件夹`。诊断 `rowTarget=smb`、
    /// `smbMountSharesOverlapSource=true`、`smbMountHostMatchesSource=false`、
    /// `smbMountCount=3` ⇒ 共享名对得上、主机对不上、账号**没有**。
    /// 旧判据把「没有账号」当成「账号不同」⇒ 返回空 ⇒ 双击打开 File Station 网页。
    func testOpenCandidatesAcceptsAMountWithoutAUserSegment() {
        let mount = anonymousMount()
        XCTAssertNil(mount.username, "前提：这条挂载的 origin 里没有 user 段")
        let matched = SMBMountCandidate.openCandidates(for: "tianyihuaxialu.synology.me",
                                                       shares: ["天一集团共享文件夹"],
                                                       preferredUser: "李青宇", in: [mount])
        XCTAssertEqual(matched.map(\.mountRoot.path), [mount.mountRoot.path],
                       "★ 缺证据不是反证据：没有账号段的挂载要按唯一共享名认（旧实现这里开网页）")
    }

    /// ★ 反面：挂载**明确写着**别的账号 ⇒ 那是相反证据，照样不认。
    ///
    /// 这一条保证「放宽」没有把 `testAnotherAccountOnTheSameShareIsNotThisSource`
    /// 守的安全边界一起吃掉了。
    func testOpenCandidatesRejectsAMountExplicitlyUsingAnotherAccount() {
        let other = SMBMountCandidate.parse(origin: "//someone-else@192.168.0.88/天一集团共享文件夹",
                                            mountPath: "/Volumes/天一集团共享文件夹")!
        XCTAssertTrue(SMBMountCandidate.openCandidates(for: "tianyihuaxialu.synology.me",
                                                       shares: ["天一集团共享文件夹"],
                                                       preferredUser: "李青宇", in: [other]).isEmpty,
                      "挂载写着别人的账号 ⇒ 那是另一台设备/另一个账号，宁可退回网页")
    }

    /// ★ 唯一性判据不动：同名共享挂在两台主机上 ⇒ 一条都不认，别猜。
    func testOpenCandidatesStillRefusesTwoAnonymousHosts() {
        let a = anonymousMount(host: "192.168.0.88")
        let b = anonymousMount(host: "192.168.0.89")
        XCTAssertTrue(SMBMountCandidate.openCandidates(for: "tianyihuaxialu.synology.me",
                                                       shares: ["天一集团共享文件夹"],
                                                       preferredUser: "李青宇", in: [a, b]).isEmpty,
                      "两台都没账号段时更分不清是哪台，猜错就是打开另一台的同名文件")
    }

    /// 主机名对得上时，第一档直接命中，不受兜底逻辑影响。
    func testOpenCandidatesPrefersTheExactHost() {
        let exact = anonymousMount(host: "tianyihuaxialu.synology.me")
        let anonymous = anonymousMount(host: "192.168.0.88")
        let matched = SMBMountCandidate.openCandidates(for: "tianyihuaxialu.synology.me",
                                                       shares: ["天一集团共享文件夹"],
                                                       preferredUser: "李青宇", in: [anonymous, exact])
        XCTAssertEqual(matched.map(\.mountRoot.path), [exact.mountRoot.path],
                       "主机精确命中就只认它，不该再拉上同名的另一台")
    }

    /// 来源侧没有账号（飞牛授权码那种）时，兜底同样按唯一共享名认。
    func testOpenCandidatesWorksWhenTheSourceHasNoAccountEither() {
        let mount = anonymousMount(host: "192.168.31.2", share: "共享文档")
        XCTAssertEqual(SMBMountCandidate.openCandidates(for: "fn.qingxing.icu", shares: ["共享文档"],
                                                        preferredUser: nil, in: [mount]).count, 1)
    }
}
