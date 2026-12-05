import Foundation

public enum NASResultOpening {
    private final class Pending: Sendable {
        private let box: LockedBox<CheckedContinuation<SearchOpenTarget, Error>?>
        init(_ continuation: CheckedContinuation<SearchOpenTarget, Error>) {
            box = LockedBox(continuation)
        }
        func finish(_ result: Result<SearchOpenTarget, Error>) {
            let current = box.update { value -> CheckedContinuation<SearchOpenTarget, Error>? in
                let current = value
                value = nil
                return current
            }
            current?.resume(with: result)
        }
    }

    static func checkMounts(fallback: SearchOpenTarget, timeout: TimeInterval = Limits.mountVerifySeconds,
                            resolve: @escaping @Sendable () throws -> SearchOpenTarget) async throws -> SearchOpenTarget {
        try await withCheckedThrowingContinuation { continuation in
            let pending = Pending(continuation)
            DispatchQueue.global(qos: .userInitiated).async { pending.finish(Result { try resolve() }) }
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + timeout) {
                pending.finish(.success(fallback))
            }
        }
    }

    public static func unverifiedFallbackTarget(for row: SearchResult, vendor: NASSourceConfig.Vendor,
                                                origin: WebOrigin, locator: NASLocator,
                                                smbMounts: [SMBMountCandidate],
                                                webDAVMounts: [WebDAVMountCandidate]) throws -> SearchOpenTarget {
        try target(for: row, vendor: vendor, origin: origin, locator: locator,
                   smbMounts: smbMounts, webDAVMounts: webDAVMounts, verify: false)
    }

    public static func target(for row: SearchResult, vendor: NASSourceConfig.Vendor,
                              origin: WebOrigin, locator: NASLocator,
                              smbMounts: [SMBMountCandidate], webDAVMounts: [WebDAVMountCandidate],
                              verify: Bool = true) throws -> SearchOpenTarget {
        guard row.sourceID == locator.sourceID, locator.contains(path: row.path),
              row.path.hasPrefix("/"), RelativePath.isSafe(String(row.path.dropFirst())) else {
            throw FlashFindError.message("目标不在此来源的授权目录中，请重新搜索")
        }
        switch vendor {
        case .openlist:
            guard case .webURL(let fallback) = row.openTarget,
                  origin.admits(fallback), fallback.path == row.path,
                  fallback.user == nil, fallback.password == nil,
                  fallback.query == nil, fallback.fragment == nil else {
                throw FlashFindError.message("没有有效的网页打开地址，请重新搜索")
            }
            for mount in WebDAVMountCandidate.matching(origin: origin, preferredUser: locator.preferredSMBUser,
                                                       in: webDAVMounts) where mount.isDAVEndpoint {
                if let local = localFile(row.path, remoteRoot: mount.logicalRoot,
                                         mountRoot: mount.mountRoot, verify: verify) {
                    return .mountedFile(local)
                }
            }
            return .webURL(fallback)
        case .synology:
            guard let share = row.path.split(separator: "/").first.map(String.init) else {
                throw FlashFindError.message("无效的共享路径")
            }
            let mounts = SMBMountCandidate.openCandidates(for: locator.host, shares: [share],
                                                          preferredUser: locator.preferredSMBUser,
                                                          in: smbMounts)
                .sorted {
                    ($0.username == locator.preferredSMBUser ? 0 : 1) < ($1.username == locator.preferredSMBUser ? 0 : 1)
                }
            for mount in mounts {
                if let local = localFile(row.path, remoteRoot: "/" + share, mountRoot: mount.mountRoot, verify: verify) {
                    return .mountedFile(local)
                }
            }
            var url = URLComponents()
            url.scheme = origin.scheme; url.host = origin.host; url.port = origin.port; url.path = "/"
            let unreserved = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
            guard let path = row.path.addingPercentEncoding(withAllowedCharacters: unreserved) else {
                throw FlashFindError.message("无法生成网页打开地址")
            }
            url.queryItems = [URLQueryItem(name: "launchApp", value: "SYNO.SDS.App.FileStation3.Instance"),
                              URLQueryItem(name: "launchParam", value: "openfile=" + path)]
            guard let fallback = url.url else { throw FlashFindError.message("无法生成网页打开地址") }
            return .webURL(fallback)
        case .fnos:
            if let local = localMountedTarget(for: row, locator: locator, smbMounts: smbMounts,
                                              allowShareNameOnly: true, verify: verify) {
                return .mountedFile(local)
            }
            if let local = mountedShareMatchingPathSegment(for: row, smbMounts: smbMounts, verify: verify) {
                return .mountedFile(local)
            }
            return row.openTarget
        default:
            return row.openTarget
        }
    }

    public static func localMountedTarget(for row: SearchResult, locator: NASLocator,
                                          smbMounts: [SMBMountCandidate],
                                          allowShareNameOnly: Bool = false,
                                          verify: Bool = true) -> URL? {
        guard case .smbLocation(let smb) = row.openTarget else { return nil }
        let parts = smb.path.split(separator: "/").map(String.init)
        guard parts.count >= 2 else { return nil }
        let share = parts[0]
        let inside = Array(parts.dropFirst())
        let mounts = SMBMountCandidate.matching(host: locator.host, shares: [share],
                                                preferredUser: locator.preferredSMBUser,
                                                allowShareNameOnly: allowShareNameOnly,
                                                in: smbMounts)
        for mount in mounts {
            if let local = localFile(segments: inside, mountRoot: mount.mountRoot, verify: verify) {
                return local
            }
        }
        return nil
    }

    static func mountedShareMatchingPathSegment(for row: SearchResult,
                                                smbMounts: [SMBMountCandidate],
                                                verify: Bool = true) -> URL? {
        let segments = row.path.split(separator: "/").map(String.init)
        guard segments.count >= 2 else { return nil }
        for index in stride(from: segments.count - 1, through: 1, by: -1) {
            let name = segments[index]
            let mounts = smbMounts.filter { $0.shareName == name }
            guard mounts.count == 1 else { continue }
            let mountRoot = mounts[0].mountRoot
            let inside = Array(segments[(index + 1)...])
            if inside.isEmpty {
                if verify, !FileManager.default.fileExists(atPath: mountRoot.path) { continue }
                return mountRoot
            }
            if let local = localFile(segments: inside, mountRoot: mountRoot, verify: verify) {
                return local
            }
        }
        return nil
    }

    private static func localFile(segments: [String], mountRoot: URL, verify: Bool = true) -> URL? {
        guard !segments.isEmpty,
              segments.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
              RelativePath.isSafe(segments.joined(separator: "/")) else { return nil }
        let file = segments.reduce(mountRoot) { $0.appendingPathComponent($1) }
        guard verify else { return file }
        let root = mountRoot.resolvingSymlinksInPath().standardizedFileURL
        let target = file.resolvingSymlinksInPath().standardizedFileURL
        guard target.path.hasPrefix(root.path + "/"),
              FileManager.default.fileExists(atPath: target.path) else { return nil }
        return target
    }

    private static func localFile(_ path: String, remoteRoot: String, mountRoot: URL,
                                  verify: Bool = true) -> URL? {
        guard remoteRoot.isEmpty || path == remoteRoot || path.hasPrefix(remoteRoot + "/") else { return nil }
        let inside = remoteRoot.isEmpty ? String(path.dropFirst()) : RelativePath.relative(path, under: remoteRoot)
        guard inside.isEmpty || RelativePath.isSafe(inside) else { return nil }
        guard verify else {
            return inside.isEmpty ? mountRoot : mountRoot.appendingPathComponent(inside)
        }
        let root = mountRoot.resolvingSymlinksInPath().standardizedFileURL
        let target = (inside.isEmpty ? root : root.appendingPathComponent(inside)).resolvingSymlinksInPath().standardizedFileURL
        guard target.path == root.path || target.path.hasPrefix(root.path + "/"),
              FileManager.default.fileExists(atPath: target.path) else { return nil }
        return target
    }
}

extension NASSearchProvider {
    public func preferredOpenTarget(_ row: SearchResult) async throws -> SearchOpenTarget {
        let vendor = config.vendor
        guard vendor == .synology || vendor == .openlist else { return row.openTarget }
        guard let origin = webOrigin else { throw FlashFindError.message("来源地址无效") }
        let snapshot = locatorSnapshot
        let smbMounts = vendor == .synology ? (try? SMBMountCandidate.discover()) ?? [] : []
        let davMounts = vendor == .openlist ? WebDAVMountCandidate.discover() : []
        let fallback = try NASResultOpening.unverifiedFallbackTarget(
            for: row, vendor: vendor, origin: origin, locator: snapshot,
            smbMounts: smbMounts, webDAVMounts: davMounts)
        return try await NASResultOpening.checkMounts(fallback: fallback) {
            try NASResultOpening.target(for: row, vendor: vendor, origin: origin, locator: snapshot,
                                        smbMounts: smbMounts, webDAVMounts: davMounts)
        }
    }
}
