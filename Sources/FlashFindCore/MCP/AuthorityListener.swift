import Foundation

public final class AuthorityListener: @unchecked Sendable {

    public enum StartResult: Equatable, Sendable {
        case listening(String)

        case ownedByAnotherInstance
        case failed(String)

        public var isListening: Bool {
            if case .listening = self { return true }
            return false
        }
    }

    private let path: String
    private let limits: AuthorityLimits
    private let service: any AuthorityServing
    private let log: @Sendable (String) -> Void

    @Sendable
    public static func stderrLog(_ line: String) {
        FileHandle.standardError.write(Data(("flashfind-app: " + line + "\n").utf8))
    }

    private let acceptQueue = DispatchQueue(label: "flashfind.authority.accept")
    private let connectionQueue = DispatchQueue(label: "flashfind.authority.connection",
                                                attributes: .concurrent)
    private let stateLock = NSLock()
    private var source: DispatchSourceRead?
    private var listenFD: Int32 = -1
    private var ownsSocketFile = false

    public init(path: String = AuthoritySocketPath.standard(),
                service: any AuthorityServing,
                limits: AuthorityLimits = AuthorityLimits(),
                log: @escaping @Sendable (String) -> Void = AuthorityListener.stderrLog) {
        self.path = path
        self.service = service
        self.limits = limits
        self.log = log
    }

    deinit { stop() }

    public var isListening: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return source != nil
    }

    public var socketPath: String { path }

    public func start() -> StartResult {
        if isListening { return .listening(path) }

        let directory = AuthoritySocketPath.directory(of: path)
        do {
            try FileManager.default.createDirectory(atPath: directory,
                                                    withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        } catch {
            return .failed("could not create the IPC directory")
        }

        guard chmod(directory, 0o700) == 0 else {
            return .failed("could not restrict the IPC directory")
        }

        let fd: Int32
        do {
            fd = try UnixSocket.bind(path)
        } catch let error as UnixSocketError {
            guard case .system(_, let code) = error.kind, code == EADDRINUSE else {
                return .failed("could not bind the IPC socket")
            }

            if UnixSocketAuthorityLink.ping(path: path, limits: limits) {
                log("another instance owns the IPC socket")
                return .ownedByAnotherInstance
            }
            log("ipc stale socket detected, unlinked")
            unlink(path)
            do {
                fd = try UnixSocket.bind(path)
            } catch let error as UnixSocketError {

                if case .system(_, let code) = error.kind, code == EADDRINUSE {
                    log("another instance owns the IPC socket")
                    return .ownedByAnotherInstance
                }
                return .failed("could not bind the IPC socket")
            } catch {
                return .failed("could not bind the IPC socket")
            }
        } catch {
            return .failed("could not bind the IPC socket")
        }

        guard chmod(path, 0o600) == 0 else {
            close(fd)
            unlink(path)
            return .failed("could not restrict the IPC socket")
        }

        do {
            try UnixSocket.listen(fd)
        } catch {
            close(fd)
            unlink(path)
            return .failed("could not listen on the IPC socket")
        }

        let flags = fcntl(fd, F_GETFL, 0)
        if flags >= 0 { _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK) }

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: acceptQueue)
        source.setEventHandler { [weak self] in self?.acceptPending() }
        source.setCancelHandler { close(fd) }

        stateLock.lock()
        self.source = source
        self.listenFD = fd
        self.ownsSocketFile = true
        stateLock.unlock()

        source.resume()
        log("listening on the IPC socket")
        return .listening(path)
    }

    public func stop() {
        stateLock.lock()
        let source = self.source
        let owns = self.ownsSocketFile
        self.source = nil
        self.ownsSocketFile = false
        self.listenFD = -1
        stateLock.unlock()

        source?.cancel()
        if owns { unlink(path) }
    }

    private func acceptPending() {

        for _ in 0..<32 {
            let client = accept(listenFD, nil, nil)
            if client < 0 {
                if errno == EINTR { continue }
                return
            }
            _ = fcntl(client, F_SETFD, FD_CLOEXEC)

            UnixSocket.suppressSIGPIPE(client)

            let flags = fcntl(client, F_GETFL, 0)
            if flags >= 0 { _ = fcntl(client, F_SETFL, flags & ~O_NONBLOCK) }

            connectionQueue.async { [weak self] in self?.serve(client) }
        }
    }

    private func serve(_ fd: Int32) {
        defer { close(fd) }

        guard let uid = UnixSocket.peerUID(fd) else {
            log("rejected a connection with no peer credentials")
            return
        }
        guard AuthorityPeer.accepts(peerUID: uid) else {

            log("rejected a connection from another user")
            return
        }

        let line: Data
        do {

            line = try UnixSocket.readLine(
                fd,
                maxBytes: limits.maxRequestBytes,
                deadline: Date().addingTimeInterval(limits.readIdleTimeout),
                idleTimeout: limits.readIdleTimeout)
        } catch let error as UnixSocketError where error.kind == .tooLarge {

            respond(fd, AuthorityWire.failure(id: "",
                                              code: "invalid_argument",
                                              message: "request too large"))
            log("rejected an oversized request")
            return
        } catch {

            return
        }

        guard let request = try? AuthorityWire.decodeRequest(line) else {
            respond(fd, AuthorityWire.failure(id: "",
                                              code: "invalid_argument",
                                              message: "The request is not a readable message."))
            return
        }
        guard request.v == AuthorityWire.version else {
            respond(fd, AuthorityWire.failure(id: request.id,
                                              code: "invalid_argument",
                                              message: "Unsupported local protocol version."))
            return
        }

        if request.op == AuthorityWire.Operation.ping.rawValue {
            respond(fd, AuthorityWire.pong(id: request.id))
            return
        }

        guard let op = request.operation else {

            respond(fd, AuthorityWire.failure(id: request.id,
                                              code: "unknown_tool",
                                              message: "Unknown tool '\(request.op)'. "
                                                     + "Call tools/list to see the available tools."))
            return
        }

        let job = AuthorityJob(id: request.id,
                               op: op,
                               arguments: request.args,
                               history: request.context)
        respond(fd, response(for: run(job), id: request.id))
    }

    private func run(_ job: AuthorityJob) -> ToolOutcome {
        let box = OutcomeBox()
        let semaphore = DispatchSemaphore(value: 0)

        Task.detached { [service] in
            let outcome = await service.handle(job)
            box.set(outcome)
            semaphore.signal()
        }

        if semaphore.wait(timeout: .now() + limits.requestTimeout) == .timedOut {
            return .failure(code: UnixSocketAuthorityLink.timeoutCode,
                            message: "FlashFind did not finish this request in time.")
        }
        return box.value ?? .failure(code: UnixSocketAuthorityLink.internalCode,
                                     message: "FlashFind lost the answer to this request.")
    }

    private func response(for outcome: ToolOutcome, id: String) -> AuthorityWire.Response {
        switch outcome {
        case .success(let json):
            guard let value = try? AuthorityWire.value(fromJSON: json) else {
                return AuthorityWire.failure(id: id,
                                             code: UnixSocketAuthorityLink.internalCode,
                                             message: "FlashFind produced an unreadable result.")
            }
            return AuthorityWire.Response(id: id, ok: true, result: value)

        case .failure(let code, let message):
            return AuthorityWire.failure(id: id, code: code, message: message)
        }
    }

    private func respond(_ fd: Int32, _ response: AuthorityWire.Response) {
        guard var data = try? AuthorityWire.line(response) else { return }

        if data.count > limits.maxResponseBytes {

            log("response too large")
            let fallback = AuthorityWire.failure(id: response.id,
                                                 code: UnixSocketAuthorityLink.internalCode,
                                                 message: "response too large")
            guard let replacement = try? AuthorityWire.line(fallback) else { return }
            data = replacement
        }
        try? UnixSocket.writeAll(fd, data)
    }
}

private final class OutcomeBox: Sendable {

    private let stored = LockedBox<ToolOutcome?>(nil)

    func set(_ outcome: ToolOutcome) { stored.snapshot = outcome }
    var value: ToolOutcome? { stored.snapshot }
}
