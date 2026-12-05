import Foundation
import Darwin

public enum SMBReachability {
    public static let standardPort: UInt16 = 445

    public static func isReachable(host: String,
                                   port: UInt16 = standardPort,
                                   timeout: TimeInterval = 1.5) async -> Bool {
        let name = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return false }
        return await Task.detached(priority: .utility) {
            probe(host: name, port: port, timeout: timeout)
        }.value
    }

    static func probe(host: String, port: UInt16, timeout: TimeInterval) -> Bool {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        hints.ai_protocol = IPPROTO_TCP
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, String(port), &hints, &list) == 0, let head = list else { return false }
        defer { freeaddrinfo(list) }

        var cursor: UnsafeMutablePointer<addrinfo>? = head
        while let info = cursor {
            if connectOnce(info.pointee, timeout: timeout) { return true }
            cursor = info.pointee.ai_next
        }
        return false
    }

    private static func connectOnce(_ info: addrinfo, timeout: TimeInterval) -> Bool {
        guard info.ai_addr != nil else { return false }
        let fd = socket(info.ai_family, info.ai_socktype, info.ai_protocol)
        guard fd >= 0 else { return false }
        defer { close(fd) }

        let flags = fcntl(fd, F_GETFL, 0)
        guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) >= 0 else { return false }

        if connect(fd, info.ai_addr, info.ai_addrlen) == 0 { return true }
        guard errno == EINPROGRESS else { return false }

        var descriptor = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
        let millis = Int32(max(1, timeout * 1000))
        guard poll(&descriptor, 1, millis) > 0 else { return false }

        var error: Int32 = 0
        var length = socklen_t(MemoryLayout<Int32>.size)
        guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &length) == 0 else { return false }
        return error == 0
    }
}
