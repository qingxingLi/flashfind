import Foundation
import Darwin
import CryptoKit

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

        components.user = nil; components.password = nil; components.query = nil; components.fragment = nil
        guard let safe = components.url?.absoluteString else { return nil }
        let identity = safe + "\0" + mountPath + "\0" + (user ?? "")
        let id = SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
        return SMBMountCandidate(id: id, host: host, shareName: String(shares[0]), mountRoot: URL(fileURLWithPath: mountPath),
                                 username: user?.isEmpty == false ? user : nil, safeSMBURL: safe)
    }

    public func matches(smbEndpoint: String) -> Bool {
        guard let url = URLComponents(string: smbEndpoint), url.scheme == "smb",
              url.user == nil, url.password == nil else { return false }
        return url.host?.lowercased() == host.lowercased()
            && url.path.split(separator: "/").first.map(String.init) == shareName
    }

    public static func matching(host: String, shares: Set<String>,
                                preferredUser: String?,
                                allowShareNameOnly: Bool = false,
                                in mounts: [SMBMountCandidate]) -> [SMBMountCandidate] {
        let exact = mounts.filter {
            $0.host.caseInsensitiveCompare(host) == .orderedSame && shares.contains($0.shareName)
        }
        if !exact.isEmpty { return exact }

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

        guard allowShareNameOnly else { return [] }

        let byShare = mounts.filter { shares.contains($0.shareName) }
        let hosts = Set(byShare.map { $0.host.lowercased() })
        return hosts.count == 1 ? byShare : []
    }

    public static func openCandidates(for host: String, shares: Set<String>, preferredUser: String?,
                                      in mounts: [SMBMountCandidate]) -> [SMBMountCandidate] {
        let direct = matching(host: host, shares: shares, preferredUser: preferredUser, in: mounts)
        if !direct.isEmpty { return direct }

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

    public static func candidate(origin: String, mountPath: String, fileSystem: String) -> SMBMountCandidate? {
        guard fileSystem == "smbfs" || fileSystem == "afpfs" else { return nil }
        return parse(origin: origin, mountPath: mountPath)
    }
}
