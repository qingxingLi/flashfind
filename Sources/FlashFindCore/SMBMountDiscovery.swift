import Foundation
import Darwin
import CryptoKit

/// 本机已挂载的 NAS 共享。
///
/// 名字沿用 `SMBMountCandidate`：它最初只收 smbfs，现在 smbfs / afpfs 都收
/// （见 `candidate(origin:mountPath:fileSystem:)`），但语义没变——
/// 「这台 Mac 上已经连好、能直接当路径用的一个共享」。
public struct SMBMountCandidate: Identifiable, Hashable, Sendable {
    public let id: String
    public let host: String
    public let shareName: String
    public let mountRoot: URL
    public let username: String?
    public let safeSMBURL: String
    public static func parse(origin: String, mountPath: String) -> SMBMountCandidate? {
        guard origin.hasPrefix("//"), var components = URLComponents(string: "smb:" + origin),
              let host = components.host, !host.isEmpty else { return nil }
        let shares = components.path.split(separator: "/")
        guard shares.count == 1, !mountPath.isEmpty, mountPath.hasPrefix("/"), mountPath != "/" else { return nil }
        let user = components.user
        // Neither origin nor password is retained, logged or offered for import.
        components.user = nil; components.password = nil; components.query = nil; components.fragment = nil
        guard let safe = components.url?.absoluteString else { return nil }
        let identity = safe + "\0" + mountPath + "\0" + (user ?? "")
        let id = SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
        return SMBMountCandidate(id: id, host: host, shareName: String(shares[0]), mountRoot: URL(fileURLWithPath: mountPath),
                                 username: user?.isEmpty == false ? user : nil, safeSMBURL: safe)
    }
    /// 判断某个来源的 SMB 端点是不是这条挂载记录本身的共享。
    ///
    /// 判定原来写在 App 层（AppModel），那里**没有测试能覆盖**——
    /// App 是可执行目标，测试目标依赖不了它。四条约束（协议是 smb、
    /// 端点不带账号口令、主机相同、共享名是路径第一段）任何一条松掉
    /// 都会把别的共享绑到这个来源上，所以搬到这里用测试钉住。
    ///
    /// - Note: 端点里带 user/password 的一律不算匹配：那种 URL 不是
    ///   「这台机器已挂载的共享」，而是别人给的一条带凭据的连接串。
    public func matches(smbEndpoint: String) -> Bool {
        guard let url = URLComponents(string: smbEndpoint), url.scheme == "smb",
              url.user == nil, url.password == nil else { return false }
        return url.host?.lowercased() == host.lowercased()
            && url.path.split(separator: "/").first.map(String.init) == shareName
    }
    /// 这个来源能用到的挂载：主机精确匹配优先，认不出来时再按「共享名 + 登录账号」认亲，
    /// 账号也不知道时最后按「共享名只挂在一台主机上」认。
    ///
    /// ## 为什么需要第二档（2026-10-29 真机报障）
    ///
    /// 用户来源里填的是**域名**（`oec.qingxing.icu`），Finder 里挂的是
    /// `smb://admin1@192.168.0.96/李青宇`。主机名永远对不上 ⇒ 旧实现一律当成
    /// 「没挂载」，双击打开浏览器。用户：「群晖登陆域名还是打不开本地的 smb 连接」。
    ///
    /// ★ 域名与 IP 之间**没有可靠的换算**，不能拿 DNS 判同一性：同一台机器上实测，
    ///   该域名被解析成代理的 fake-ip（`198.18.x.x`），反向解析挂载 IP 是 NXDOMAIN。
    ///   靠 DNS 只会在某些网络里灵、某些网络里静默不灵。
    ///
    /// 能用的旁证是「**谁在登录这个共享**」：SMB 的登录账号就是 NAS 账号，用户在同一台
    /// 设备上两处填的是同一个账号（同一台群晖不会给你两个不同的管理账号名）。
    /// 于是第二档要求：共享名相同 **且** 登录账号相同，**且命中的挂载只落在一台主机上**。
    ///
    /// ★ 为什么必须「唯一一台」：两台 NAS 都用同名管理账号挂着同名共享（`Photo` 这种
    ///   太常见）时，猜哪台都可能把用户带到**另一台设备上的同名文件**——看到的是别人的
    ///   照片、或者一个同名但内容不同的文件。那比老老实实打开网页糟得多，所以宁可退回网页。
    ///
    /// - Parameters:
    ///   - host: 来源主机（可能是域名、IP 或 QuickConnect ID）。
    ///   - shares: 本来源已授权的共享名（不带前导斜杠）。
    ///   - preferredUser: 本来源的登录账号（`smbUsername`，缺省时用 DSM 账号）。
    ///   - allowShareNameOnly: 是否允许最后一档「只按共享名认」。fnOS 与群晖的打开链
    ///     传 true（各自理由见函数体），OpenList 走 WebDAV 线不用这里。
    public static func matching(host: String, shares: Set<String>,
                                preferredUser: String?,
                                allowShareNameOnly: Bool = false,
                                in mounts: [SMBMountCandidate]) -> [SMBMountCandidate] {
        let exact = mounts.filter {
            $0.host.caseInsensitiveCompare(host) == .orderedSame && shares.contains($0.shareName)
        }
        if !exact.isEmpty { return exact }
        // 第二档：共享名 + 登录账号。账号对得上时这条证据最强，先走。
        if let user = preferredUser?.trimmingCharacters(in: .whitespacesAndNewlines),
           !user.isEmpty {
            let byAccount = mounts.filter {
                shares.contains($0.shareName)
                    && $0.username?.caseInsensitiveCompare(user) == .orderedSame
            }
            if !byAccount.isEmpty {
                let hosts = Set(byAccount.map { $0.host.lowercased() })
                if hosts.count != 1 { return [] }
                return byAccount
            }
        }
        // 第三档（2026-10-29 真机）：**只按共享名认**，要求这个名字只挂在一台主机上。
        //
        // 只有 fnOS 走这一档（`allowShareNameOnly`），因为它的情形是「两条前档
        // 都拿不到证据，而退路是一条死路」：
        //   · 飞牛走 OAuth 授权码登录，来源配置里**没有账号**（`username` 恒为空串），
        //     第二档永远没证据；
        //   · 它的网页出口只是站点首页（桌面），浏览器没有会话时就是**登录页** ——
        //     用户点了等于没打开。真机：`/Volumes/共享文档/示例发票.pdf` 明明可读，
        //     双击打开的是飞牛登录页。
        // 群晖 / OpenList **默认不进这一档**：它们的退路（File Station 网页 / WebDAV 已经
        // 另有「唯一候选」判据）都还能用，无条件放宽只会多出「打开另一台设备上同名
        // 文件」的风险 —— 用户会以为那是同一个文件而改错。
        //
        // ★ 但群晖在 `openCandidates` 里会带着**更严的候选集**进来（剔除明确挂着别的
        //   账号的挂载）。理由见那个方法：挂载表里没有账号段是「不知道」，不是「不同」。
        guard allowShareNameOnly else { return [] }
        // 安全性靠唯一性：一台上不会有两个同名共享；两台都挂同名共享时这里返回空
        // （宁可退回网页，也不猜是哪一台）。共享名本身是**设备说的**
        // （飞牛来自 `file.share.info`，不是我们猜的）。
        let byShare = mounts.filter { shares.contains($0.shareName) }
        let hosts = Set(byShare.map { $0.host.lowercased() })
        return hosts.count == 1 ? byShare : []
    }

    /// 打开链要用的**整套**判据（群晖）：主机精确 → 共享名 + 账号 → 唯一共享名兜底。
    ///
    /// 单一出处：`NASResultOpening` 的核验与免核验兜底、`NASSearchProvider` 的
    /// `mountCandidates` / `verifiedFileURL` / `resolve` 全调这里。那几处必须同口径——
    /// 分开各写一份的后果是「双击能开、在访达中显示却在重新挂载」这类前后矛盾。
    ///
    /// ## 第三档为什么群晖也要用（2026-11-03 真机报障）
    ///
    /// 来源填的是 DDNS 域名（`tianyihuaxialu.synology.me`），访达里挂着
    /// `//192.168.0.88/天一集团共享文件夹` —— **挂载表里根本没有账号段**
    /// （macOS 把凭据存进钥匙串，`f_mntfromname` 只写 `//host/share`）。
    /// 旧判据第二档要求「共享名 + 账号相同」，于是「不知道账号」被当成「账号不同」
    /// ⇒ 返回空 ⇒ 双击打开网页。现场诊断：`rowTarget=smb`、
    /// `smbMountSharesOverlapSource=true`、`smbMountHostMatchesSource=false`。
    ///
    /// ★ **缺证据 ≠ 反证据**：挂载侧没写账号是「不知道」，挂载侧写着别的账号才是
    ///   「不是这台」。后者在这一档里继续排除（`testAnotherAccountOnTheSameShareIsNotThisSource`）。
    /// ★ 唯一性判据不动：同名共享挂了两台 ⇒ 一条都不认，宁可退回网页。
    ///
    /// - Parameter shares: 本来源已授权的共享名。多位置来源传整个集合。
    public static func openCandidates(for host: String, shares: Set<String>, preferredUser: String?,
                                      in mounts: [SMBMountCandidate]) -> [SMBMountCandidate] {
        let direct = matching(host: host, shares: shares, preferredUser: preferredUser, in: mounts)
        if !direct.isEmpty { return direct }
        // 兜底候选：剔掉「明确挂着别的账号」的挂载，其余（含没有账号段的）保留。
        let mine = preferredUser?.trimmingCharacters(in: .whitespacesAndNewlines)
        let plausible = mounts.filter { mount in
            guard let mounted = mount.username, let mine, !mine.isEmpty else { return true }
            return mounted.caseInsensitiveCompare(mine) == .orderedSame
        }
        return matching(host: host, shares: shares, preferredUser: nil,
                        allowShareNameOnly: true, in: plausible)
    }

    public static func discover() throws -> [SMBMountCandidate] {
        var mounts: UnsafeMutablePointer<statfs>?
        let count = getmntinfo(&mounts, MNT_NOWAIT)
        guard count > 0, let mounts else { throw FlashFindError.message("无法读取本机挂载表：" + String(cString: strerror(errno))) }
        var found: [SMBMountCandidate] = []
        for index in 0..<Int(count) {
            var mount = mounts[index]
            let type = withUnsafePointer(to: &mount.f_fstypename) { String(cString: UnsafeRawPointer($0).assumingMemoryBound(to: CChar.self)) }
            let origin = withUnsafePointer(to: &mount.f_mntfromname) { String(cString: UnsafeRawPointer($0).assumingMemoryBound(to: CChar.self)) }
            let path = withUnsafePointer(to: &mount.f_mntonname) { String(cString: UnsafeRawPointer($0).assumingMemoryBound(to: CChar.self)) }
            if let candidate = candidate(origin: origin, mountPath: path, fileSystem: type) { found.append(candidate) }
        }
        return found.sorted { $0.mountRoot.path < $1.mountRoot.path }
    }

    /// 一条挂载记录能不能算「这台 Mac 上已经连好的共享」。
    ///
    /// `smbfs` 与 `afpfs` 都算：打开文件用的是挂载后的**文件系统路径**，
    /// 与传输协议无关。老款群晖（DS124 这类）很多人是早年用 AFP 连的，
    /// 只认 smbfs 会让它「能搜到、点开却报尚未连接共享」——真机 bug。
    ///
    /// 别的文件系统一律不算：本地磁盘、NFS、WebDAV 与「这台 NAS 的这个共享」
    /// 不是一回事，误认会把结果解析到不相干的目录里。
    public static func candidate(origin: String, mountPath: String, fileSystem: String) -> SMBMountCandidate? {
        guard fileSystem == "smbfs" || fileSystem == "afpfs" else { return nil }
        return parse(origin: origin, mountPath: mountPath)
    }
}

/// Test stores can be in memory, so model regressions never touch production preferences.
public protocol ClientPreferences: AnyObject {
    func object(forKey key: String) -> Any?
    func set(_ value: Any?, forKey key: String)
}
extension UserDefaults: ClientPreferences {}
public extension ClientPreferences {
    func string(forKey key: String) -> String? { object(forKey: key) as? String }
    func bool(forKey key: String) -> Bool { object(forKey: key) as? Bool ?? false }
    func stringArray(forKey key: String) -> [String]? { object(forKey: key) as? [String] }
    func data(forKey key: String) -> Data? { object(forKey: key) as? Data }
}

public final class InMemoryClientPreferences: ClientPreferences {
    private var values: [String: Any]
    public init(values: [String: Any] = [:]) { self.values = values }
    public func object(forKey key: String) -> Any? { values[key] }
    public func set(_ value: Any?, forKey key: String) { values[key] = value }
}
