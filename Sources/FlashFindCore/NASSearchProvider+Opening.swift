import Foundation

extension NASSearchProvider {

    nonisolated func mountCandidates() -> [SMBMountCandidate] {
        let snapshot = locatorSnapshot
        return SMBMountCandidate.openCandidates(for: snapshot.host, shares: snapshot.shares,
                                                preferredUser: snapshot.preferredSMBUser,
                                                in: (try? SMBMountCandidate.discover()) ?? [])
    }

    public nonisolated static func downloadRowToTemp(_ row: SearchResult,
                                              bridge: MyNASBridgeTransport,
                                              sourceID: String) async throws -> URL {
        let reply = try await bridge.command("download", sourceID: sourceID,
                                             fields: ["path": row.path])
        guard let local = reply["localPath"] as? String, !local.isEmpty,
              FileManager.default.fileExists(atPath: local) else {
            throw FlashFindError.message("从 NAS 下载文件没有成功，请稍后重试")
        }
        return URL(fileURLWithPath: local)
    }

    nonisolated private static func mountDeviceShareResult(
        _ smb: URL, snapshot: NASLocator, service: SMBMountService) async throws -> URL {
        let parts = smb.path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count >= 2, !parts[1].isEmpty else {
            throw FlashFindError.message("这条结果的共享位置无法解析")
        }
        let share = parts[1]
        let relative = parts.dropFirst(2).joined(separator: "/")
        let target = SMBMountService.Target(host: snapshot.host, share: String(share),
                                            username: snapshot.preferredSMBUser)
        let root = try await service.mount(target)
        let file = try await service.resolve(relativePath: relative, under: root)
        guard FileManager.default.fileExists(atPath: file.path) else {
            throw FlashFindError.message("文件可能已被移动或删除。")
        }
        return file
    }

    public func verifiedOpenTarget(_ row: SearchResult) async throws -> SearchOpenTarget {
        let snapshot = locatorSnapshot
        guard snapshot.smbSharesFromDevice else {
            return .mountedFile(try await verifiedFileURL(row))
        }
        try Self.validate(row: row, against: snapshot)
        let localMounts = (try? SMBMountCandidate.discover()) ?? []
        if let local = NASResultOpening.localMountedTarget(
            for: row, locator: snapshot, smbMounts: localMounts,
            allowShareNameOnly: true) {
            return .mountedFile(local)
        }
        if let local = NASResultOpening.mountedShareMatchingPathSegment(for: row, smbMounts: localMounts) {
            return .mountedFile(local)
        }
        if case .smbLocation(let smb) = row.openTarget,
           await SMBReachabilityProbe.isReachable(host: snapshot.host) {
            guard let service = mountService else {
                throw FlashFindError.message("尚未配置 SMB 挂载服务，无法就地打开。可改用右键「下载后打开」。")
            }
            return .mountedFile(try await Self.mountDeviceShareResult(smb, snapshot: snapshot, service: service))
        }
        guard let web = webFileURL else {
            throw FlashFindError.message("这台 NAS 的文件共享（SMB）连不上，网页入口也没有拿到。请重新连接后再试，或用右键「下载后打开」。")
        }
        return .webURL(web)
    }

    public func verifiedFileURL(_ row: SearchResult) async throws -> URL {
        let snapshot = locatorSnapshot
        if snapshot.smbSharesFromDevice {
            let target = try await verifiedOpenTarget(row)
            guard case let .mountedFile(url) = target else {
                throw FlashFindError.message("SMB 连不上，这个文件只能用浏览器打开；可改用右键「下载后打开」。")
            }
            return url
        }
        guard snapshot.exposesSMBShares else {
            throw FlashFindError.message("这个来源的文件在网页上（没有 SMB 共享可挂载）。请在结果上按 Return 用浏览器打开。")
        }
        try Self.validate(row: row, against: snapshot)
        let mounts = prioritized(SMBMountCandidate.openCandidates(for: snapshot.host, shares: snapshot.shares,
                                                                  preferredUser: snapshot.preferredSMBUser,
                                                                  in: (try? SMBMountCandidate.discover()) ?? []),
                                 by: snapshot.preferredSMBUser)
        if let mounted = try? resolve(row, in: mounts, snapshot: snapshot) { return mounted }
        guard let service = mountService else {
            throw FlashFindError.message("尚未连接共享 \(snapshot.shares.sorted().joined(separator: "、"))。请先在 Finder 里连接，或在设置中挂载。")
        }
        return try await resolveAfterMount(row, snapshot: snapshot, service: service)
    }

    private static func validate(row: SearchResult, against snapshot: NASLocator) throws {
        guard row.sourceID == snapshot.sourceID else { throw FlashFindError.message("目标不属于此来源") }
        guard !snapshot.scopePrefixes.isEmpty else { throw FlashFindError.message("尚未选择搜索位置") }
        guard snapshot.contains(path: row.path) else { throw FlashFindError.message("目标不在授权共享") }
        guard let root = snapshot.owningRoot(path: row.path) else {
            throw FlashFindError.message("目标不在授权共享")
        }
        try RelativePath.validate(RelativePath.relative(row.path, under: root))
    }

    private func resolveAfterMount(_ row: SearchResult, snapshot: NASLocator, service: SMBMountService) async throws -> URL {
        guard let owningRoot = snapshot.owningRoot(path: row.path),
              let share = snapshot.owningShare(root: owningRoot) else {
            throw FlashFindError.message("目标不在授权共享")
        }
        let target = SMBMountService.Target(host: snapshot.host, share: share, username: snapshot.preferredSMBUser)
        let root = try await service.mount(target)
        let inside = RelativePath.relative(row.path, under: owningRoot)
        let file = try await service.resolve(relativePath: inside, under: root)
        guard FileManager.default.fileExists(atPath: file.path) else {
            throw FlashFindError.message("文件可能已被移动或删除。")
        }
        return file
    }

    public nonisolated func verifiedFileURLWithoutMounting(_ row: SearchResult) throws -> URL {
        let snapshot = locatorSnapshot
        guard !snapshot.smbSharesFromDevice else {
            throw FlashFindError.message("这个来源的文件在 NAS 上：SMB 可达时双击就地打开，不可达时用浏览器打开；也可用右键「下载后打开」。")
        }
        guard snapshot.exposesSMBShares else {
            throw FlashFindError.message("这个来源的文件在网页上，没有本地路径")
        }
        let mounts = prioritized(SMBMountCandidate.openCandidates(for: snapshot.host, shares: snapshot.shares,
                                                                  preferredUser: snapshot.preferredSMBUser,
                                                                  in: (try? SMBMountCandidate.discover()) ?? []),
                                 by: snapshot.preferredSMBUser)
        return try resolve(row, in: mounts, snapshot: snapshot)
    }

    private nonisolated func prioritized(_ mounts: [SMBMountCandidate], by preferred: String?) -> [SMBMountCandidate] {
        guard let preferred, !preferred.isEmpty else { return mounts }
        return mounts.sorted { lhs, rhs in
            (lhs.username == preferred ? 0 : 1) < (rhs.username == preferred ? 0 : 1)
        }
    }

    public nonisolated func resolve(_ row: SearchResult, in mounts: [SMBMountCandidate], snapshot: NASLocator? = nil) throws -> URL {
        let locator = snapshot ?? locatorSnapshot
        guard row.sourceID == locator.sourceID, let root = locator.owningRoot(path: row.path) else {
            throw FlashFindError.message("目标不在授权共享")
        }
        let inside = RelativePath.relative(row.path, under: root)
        try RelativePath.validate(inside)
        let share = locator.owningShare(root: root)
        let scoped = SMBMountCandidate.openCandidates(for: locator.host,
                                                      shares: Set([share].compactMap { $0 }),
                                                      preferredUser: locator.preferredSMBUser,
                                                      in: mounts)
        for mount in scoped {
            let mountRoot = mount.mountRoot.resolvingSymlinksInPath().standardizedFileURL
            let target = mountRoot.appendingPathComponent(inside).resolvingSymlinksInPath().standardizedFileURL
            if target.path.hasPrefix(mountRoot.path + "/"),
               FileManager.default.fileExists(atPath: target.path) { return target }
        }
        throw FlashFindError.message("未找到安全且存在的 SMB 文件，请先连接共享")
    }
}
