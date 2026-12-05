import Foundation

public struct UnixSocketError: Error, Equatable, CustomStringConvertible, Sendable {

    public enum Kind: Equatable, Sendable {

        case pathTooLong

        case system(operation: String, code: Int32)

        case tooLarge

        case idleTimeout

        case closed
    }

    public let kind: Kind

    public init(_ kind: Kind) { self.kind = kind }

    public var description: String {
        switch kind {
        case .pathTooLong:
            return "socket path is too long"
        case .system(let operation, let code):
            return "\(operation) failed errno=\(code) \(String(cString: strerror(code)))"
        case .tooLarge:
            return "payload exceeds the size limit"
        case .idleTimeout:
            return "read timed out"
        case .closed:
            return "peer closed the connection"
        }
    }

    public var meansNobodyIsListening: Bool {
        guard case .system(_, let code) = kind else { return false }
        return code == ENOENT || code == ECONNREFUSED || code == ENOTSOCK
    }
}

public enum UnixSocket {

    public static func makeSocket() throws -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw UnixSocketError(.system(operation: "socket", code: errno)) }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        suppressSIGPIPE(fd)
        return fd
    }

    public static func suppressSIGPIPE(_ fd: Int32) {
        var on: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    public static func address(_ path: String) throws -> sockaddr_un {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard bytes.count < capacity else { throw UnixSocketError(.pathTooLong) }
        withUnsafeMutablePointer(to: &address.sun_path) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: capacity) { destination in
                for (index, byte) in bytes.enumerated() { destination[index] = CChar(bitPattern: byte) }
                destination[bytes.count] = 0
            }
        }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        return address
    }

    public static func withAddress<T>(_ path: String,
                                      _ body: (UnsafePointer<sockaddr>, socklen_t) throws -> T) throws -> T {
        var address = try address(path)
        return try withUnsafePointer(to: &address) { pointer in
            try pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                try body($0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
    }

    public static func connect(_ path: String) throws -> Int32 {
        let fd = try makeSocket()
        do {
            try withAddress(path) { address, length in
                guard Darwin.connect(fd, address, length) == 0 else {
                    throw UnixSocketError(.system(operation: "connect", code: errno))
                }
            }
        } catch {
            close(fd)
            throw error
        }
        return fd
    }

    public static func bind(_ path: String) throws -> Int32 {
        let fd = try makeSocket()
        do {
            try withAddress(path) { address, length in
                guard Darwin.bind(fd, address, length) == 0 else {
                    throw UnixSocketError(.system(operation: "bind", code: errno))
                }
            }
        } catch {
            close(fd)
            throw error
        }
        return fd
    }

    public static func listen(_ fd: Int32, backlog: Int32 = 16) throws {
        guard Darwin.listen(fd, backlog) == 0 else {
            throw UnixSocketError(.system(operation: "listen", code: errno))
        }
    }

    public static func writeAll(_ fd: Int32, _ data: Data) throws {
        try data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var offset = 0
            while offset < raw.count {
                let written = write(fd, base + offset, raw.count - offset)
                if written < 0 {
                    if errno == EINTR { continue }
                    throw UnixSocketError(.system(operation: "write", code: errno))
                }
                if written == 0 { throw UnixSocketError(.closed) }
                offset += written
            }
        }
    }

    public static func waitReadable(_ fd: Int32, timeout: TimeInterval) -> Bool {
        var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        let milliseconds = Int32(max(0, min(Double(Int32.max), timeout * 1000)))
        while true {
            let ready = poll(&descriptor, 1, milliseconds)
            if ready < 0 {
                if errno == EINTR { continue }
                return false
            }
            return ready > 0
        }
    }

    public static func readLine(_ fd: Int32,
                                maxBytes: Int,
                                deadline: Date,
                                idleTimeout: TimeInterval) throws -> Data {
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        while true {
            let remaining = deadline.timeIntervalSinceNow
            let wait = buffer.isEmpty ? remaining : min(idleTimeout, remaining)
            guard wait > 0, waitReadable(fd, timeout: wait) else {
                throw UnixSocketError(.idleTimeout)
            }
            let count = read(fd, &chunk, chunk.count)
            if count == 0 { break }
            if count < 0 {
                if errno == EINTR { continue }
                throw UnixSocketError(.system(operation: "read", code: errno))
            }
            if buffer.count + count > maxBytes { throw UnixSocketError(.tooLarge) }
            buffer.append(contentsOf: chunk[0..<count])
            if buffer.contains(0x0A) { break }
        }
        if buffer.isEmpty { throw UnixSocketError(.closed) }
        return buffer
    }

    public static func peerUID(_ fd: Int32) -> uid_t? {
        var uid: uid_t = 0
        var gid: gid_t = 0
        guard getpeereid(fd, &uid, &gid) == 0 else { return nil }
        return uid
    }
}

public enum AuthorityPeer {

    public static func accepts(peerUID: uid_t, currentUID: uid_t = getuid()) -> Bool {
        peerUID == currentUID
    }
}
