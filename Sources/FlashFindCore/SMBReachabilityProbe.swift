import Foundation

public enum SMBReachabilityProbe {

    private static let cache = ReachabilityCacheBox()

    public static func isReachable(host: String, timeout: TimeInterval = 1.0) async -> Bool {
        if let cached = cache.reachable(host: host) {
            return cached
        }
        let reachable = await Task.detached(priority: .utility) { () -> Bool in
            var info: UnsafeMutablePointer<addrinfo>?
            guard getaddrinfo(host, "445", nil, &info) == 0, let first = info else { return false }
            defer { freeaddrinfo(info) }
            var current: UnsafeMutablePointer<addrinfo>? = first
            while let p = current {
                let sock = socket(p.pointee.ai_family, p.pointee.ai_socktype, p.pointee.ai_protocol)
                if sock >= 0 {
                    let flags = fcntl(sock, F_GETFL, 0)
                    _ = fcntl(sock, F_SETFL, flags | O_NONBLOCK)
                    let result = connect(sock, p.pointee.ai_addr, p.pointee.ai_addrlen)
                    var ok = result == 0
                    if !ok, errno == EINPROGRESS {
                        var fds = pollfd(fd: sock, events: Int16(POLLOUT), revents: 0)
                        if poll(&fds, 1, Int32(timeout * 1000)) > 0 {
                            var err: Int32 = 0
                            var len = socklen_t(MemoryLayout<Int32>.size)
                            getsockopt(sock, SOL_SOCKET, SO_ERROR, &err, &len)
                            ok = err == 0
                        }
                    }
                    close(sock)
                    if ok { return true }
                }
                current = p.pointee.ai_next
            }
            return false
        }.value
        cache.store(host: host, reachable: reachable)
        return reachable
    }
}

final class ReachabilityCacheBox: @unchecked Sendable {
    private struct Entry { let reachable: Bool; let at: Date }
    private let lock = NSLock()
    private var entries: [String: Entry] = [:]
    private let ttl: TimeInterval = 60

    func reachable(host: String, now: Date = Date()) -> Bool? {
        lock.lock(); defer { lock.unlock() }
        guard let entry = entries[host], now.timeIntervalSince(entry.at) < ttl else { return nil }
        return entry.reachable
    }

    func store(host: String, reachable: Bool, now: Date = Date()) {
        lock.lock(); defer { lock.unlock() }
        entries[host] = Entry(reachable: reachable, at: now)
    }
}
