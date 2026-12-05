import AppKit
import Foundation

public actor SMBMountService {
    public init() {}
    public struct Target: Sendable, Hashable {
        public let host: String
        public let share: String
        public let username: String?
        public init(host: String, share: String, username: String? = nil) {
            self.host = host; self.share = share; self.username = username
        }
        public var smbURL: URL? {
            var components = URLComponents()
            components.scheme = "smb"

            components.host = host
            components.path = "/" + share

            if let username, !username.isEmpty { components.user = username }
            return components.url
        }
        public var displayName: String { share.isEmpty ? host : "\(host)/\(share)" }
    }

    public enum MountError: LocalizedError {
        case invalidTarget
        case notAuthorized

        case unreachable(String, smbURL: String)

        case needsCredential(String, smbURL: String)
        case failed(String)

        public var errorDescription: String? {
            switch self {
            case .invalidTarget: return "共享地址不合法"
            case .notAuthorized: return "尚未获得访问该共享的授权"
            case .unreachable(let reason, _): return reason
            case .needsCredential(let reason, _): return reason
            case .failed(let reason): return reason
            }
        }

        public var manualConnectURL: String? {
            switch self {
            case .unreachable(_, let url), .needsCredential(_, let url): return url
            default: return nil
            }
        }
    }

    private var inFlight: [Target: Task<URL, Error>] = [:]

    private var resolved: [Target: URL] = [:]

    private var reachability: @Sendable (String, UInt16) async -> Bool = { host, port in
        await SMBReachability.isReachable(host: host, port: port)
    }

    func useReachability(_ probe: @escaping @Sendable (String, UInt16) async -> Bool) {
        reachability = probe
    }

    @discardableResult
    public func mount(_ target: Target) async throws -> URL {
        guard !target.host.isEmpty, !target.share.isEmpty,
              !target.host.contains("/"), !target.share.contains("/"),
              !target.share.contains("..") else { throw MountError.invalidTarget }
        if let cached = resolved[target], FileManager.default.fileExists(atPath: cached.path) { return cached }
        if let running = inFlight[target] { return try await running.value }

        let task = Task<URL, Error> { [weak self] in
            guard let self else { throw MountError.notAuthorized }
            return try await self.performMount(target)
        }
        defer { inFlight[target] = nil }
        inFlight[target] = task
        let url = try await task.value
        resolved[target] = url
        return url
    }

    public func existingMount(for target: Target) -> URL? {
        if let cached = resolved[target], FileManager.default.fileExists(atPath: cached.path) { return cached }
        return Self.currentMount(for: target)
    }

    private static func currentMount(for target: Target) -> URL? {
        guard let mounts = try? SMBMountCandidate.discover() else { return nil }
        return mounts.first {
            $0.host.caseInsensitiveCompare(target.host) == .orderedSame && $0.shareName == target.share
        }?.mountRoot
    }

    private func performMount(_ target: Target) async throws -> URL {

        if let existing = Self.currentMount(for: target) { return existing }
        guard let smbURL = target.smbURL else { throw MountError.invalidTarget }

        guard await reachability(target.host, SMBReachability.standardPort) else {
            throw MountError.unreachable(
                "SMB 文件服务不可达：\(target.host) 的 445 端口没有响应。"
                + "若你正在用公网域名连接，NAS 的 445 端口通常没有公网映射，这种方式无法在本机打开文件。"
                + "可回到同一局域网用内网地址重连，或点「在访达中连接」手动挂载。",
                smbURL: smbURL.absoluteString)
        }

        if let mounted = await requestSystemMount(smbURL) { return mounted }

        throw MountError.needsCredential(
            "共享 \(target.displayName) 还没连上，系统也没有可用凭据。"
            + "点「在访达中连接」输入账号密码，挂载成功后回来点「重试」。",
            smbURL: smbURL.absoluteString)
    }

    private nonisolated func requestSystemMount(_ smbURL: URL) async -> URL? {

        await Task.detached(priority: .userInitiated) { () -> URL? in
            let coordinator = NSFileCoordinator(filePresenter: nil)
            let box = ResumeBox()
            var coordinationError: NSError?

            coordinator.coordinate(readingItemAt: smbURL, options: [],
                                   error: &coordinationError) { actual in
                coordinator.cancel()

                let resolved = (actual.isFileURL
                                && FileManager.default.fileExists(atPath: actual.path)) ? actual : nil
                box.resume(with: resolved)
            }
            if coordinationError != nil { box.resume(with: nil) }
            return box.value
        }.value
    }

    public func resolve(relativePath: String, under mountRoot: URL) throws -> URL {
        try RelativePath.validate(relativePath)
        let root = mountRoot.resolvingSymlinksInPath().standardizedFileURL
        let target = relativePath.split(separator: "/").reduce(root) { $0.appendingPathComponent(String($1)) }
            .resolvingSymlinksInPath().standardizedFileURL
        guard target.path.hasPrefix(root.path + "/") else {
            throw MountError.failed("目标不在已连接的共享内")
        }
        return target
    }
}

private final class ResumeBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: URL??

    var value: URL? { lock.lock(); defer { lock.unlock() }; return stored ?? nil }

    func resume(with url: URL?) {
        lock.lock(); defer { lock.unlock() }
        if stored == nil { stored = .some(url) }
    }
}
