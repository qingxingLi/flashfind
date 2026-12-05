import XCTest
@testable import FlashFindCore

final class AuthoritySocketTests: XCTestCase {

    private var root = ""
    private var path = ""
    private var listeners: [AuthorityListener] = []

    override func setUpWithError() throws {
        root = "/tmp/ff-\(UUID().uuidString.prefix(8))"
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        path = root + "/mcp.sock"
    }

    override func tearDown() {
        for listener in listeners { listener.stop() }
        listeners = []
        try? FileManager.default.removeItem(atPath: root)
    }

    private func listSourcesCall() -> (tool: String, arguments: ToolArguments) {
        ("list_sources", ToolArguments())
    }

    @discardableResult
    private func start(_ service: any AuthorityServing = NotImplementedAuthorityService(),
                       limits: AuthorityLimits = AuthorityLimits())
        -> (listener: AuthorityListener, result: AuthorityListener.StartResult) {
        let listener = AuthorityListener(path: path, service: service, limits: limits, log: { _ in })
        listeners.append(listener)
        return (listener, listener.start())
    }

    private func exchange(_ payload: Data,
                          limits: AuthorityLimits = AuthorityLimits()) throws -> AuthorityWire.Response {
        let fd = try UnixSocket.connect(path)
        defer { close(fd) }
        try UnixSocket.writeAll(fd, payload)
        _ = shutdown(fd, SHUT_WR)
        let data = try UnixSocket.readLine(fd, maxBytes: limits.maxResponseBytes,
                                           deadline: Date().addingTimeInterval(3),
                                           idleTimeout: 3)
        return try AuthorityWire.decodeResponse(data)
    }

    private func exchange(_ line: String,
                          limits: AuthorityLimits = AuthorityLimits()) throws -> AuthorityWire.Response {
        try exchange(Data(line.utf8), limits: limits)
    }

    private func mode(of path: String) -> Int {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let permissions = attributes[.posixPermissions] as? NSNumber else { return -1 }
        return permissions.intValue
    }

    private func inode(of path: String) -> Int {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let number = attributes[.systemFileNumber] as? NSNumber else { return -1 }
        return number.intValue
    }

    func testDirectoryIsOwnerOnly() throws {
        let started = start()
        XCTAssertTrue(started.result.isListening, "\(started.result)")
        XCTAssertEqual(mode(of: root), 0o700, "IPC 目录必须是 0700")
    }

    func testSocketIsOwnerOnly() throws {
        let started = start()
        XCTAssertTrue(started.result.isListening, "\(started.result)")
        XCTAssertEqual(mode(of: path), 0o600, "socket 必须是 0600")
    }

    func testPeerUIDMustMatchTheCurrentUser() {
        XCTAssertTrue(AuthorityPeer.accepts(peerUID: getuid()))
        XCTAssertFalse(AuthorityPeer.accepts(peerUID: getuid() &+ 1))
    }

    func testSocketsAreCreatedWithSIGPIPESuppressed() throws {
        let fd = try UnixSocket.makeSocket()
        defer { close(fd) }

        var value: Int32 = 0
        var size = socklen_t(MemoryLayout<Int32>.size)
        XCTAssertEqual(getsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &value, &size), 0)
        XCTAssertEqual(value, 1, "socket 上没有关掉 SIGPIPE")
    }

    func testAClientThatLeavesBeforeTheResponseCannotKillTheListener() throws {
        let started = start()
        XCTAssertTrue(started.result.isListening, "\(started.result)")

        let line = try AuthorityWire.line(AuthorityWire.Request(id: "x", op: "list_sources", args: [:]))
        for _ in 0..<3 {
            let fd = try UnixSocket.connect(path)
            try UnixSocket.writeAll(fd, line)
            close(fd)
        }

        usleep(150_000)
        let pong = try exchange(try AuthorityWire.line(AuthorityWire.Request(id: "p", op: "ping", args: [:])))
        XCTAssertEqual(pong.ok, true, "监听在客户端提前断开之后不再应答")
    }

    func testPingAnswersOverTheSocket() throws {
        let started = start()
        XCTAssertTrue(started.result.isListening, "\(started.result)")
        XCTAssertTrue(UnixSocketAuthorityLink.ping(path: path, limits: AuthorityLimits()))
    }

    func testPingDoesNotDependOnTheBusinessService() throws {
        let service = RecordingService()
        service.outcome = .failure(code: "internal_error", message: "not implemented")
        let started = start(service)
        XCTAssertTrue(started.result.isListening, "\(started.result)")
        XCTAssertTrue(UnixSocketAuthorityLink.ping(path: path, limits: AuthorityLimits()))
    }

    func testMissingSocketMapsToAppUnavailable() async {
        let call = listSourcesCall()
        let outcome = await UnixSocketAuthorityLink(path: path).call(tool: call.tool,
                                                                    arguments: call.arguments)
        XCTAssertEqual(outcome,
                       .failure(code: UnixSocketAuthorityLink.appUnavailableCode,
                                message: UnixSocketAuthorityLink.appUnavailableMessage))
    }

    func testLinkRecoversAfterTheAuthorityRestarts() async {
        let link = UnixSocketAuthorityLink(path: path)
        let service = RecordingService()
        let call = listSourcesCall()

        let first = start(service)
        XCTAssertTrue(first.result.isListening, "\(first.result)")
        let up = await link.call(tool: call.tool, arguments: call.arguments)
        XCTAssertEqual(up, .success(json: #"{"ok":true}"#))

        first.listener.stop()
        let down = await link.call(tool: call.tool, arguments: call.arguments)
        XCTAssertEqual(down,
                       .failure(code: UnixSocketAuthorityLink.appUnavailableCode,
                                message: UnixSocketAuthorityLink.appUnavailableMessage))

        let second = start(service)
        XCTAssertTrue(second.result.isListening, "\(second.result)")
        let recovered = await link.call(tool: call.tool, arguments: call.arguments)
        XCTAssertEqual(recovered, .success(json: #"{"ok":true}"#),
                       "App 重启后同一个 Helper 必须恢复，不能要求重启 Helper")
    }

    func testSecondInstanceDoesNotStealTheSocket() throws {
        let first = start()
        XCTAssertTrue(first.result.isListening, "\(first.result)")
        let inodeBefore = inode(of: path)

        let second = start()
        XCTAssertEqual(second.result, .ownedByAnotherInstance)
        XCTAssertFalse(second.listener.isListening, "第二个实例不该启动 authority")

        XCTAssertEqual(inode(of: path), inodeBefore, "第二个实例换了 socket 文件")
        XCTAssertTrue(first.listener.isListening)
        XCTAssertTrue(UnixSocketAuthorityLink.ping(path: path, limits: AuthorityLimits()))
    }

    func testStaleSocketIsTakenOver() throws {
        let stale = try UnixSocket.bind(path)
        try UnixSocket.listen(stale)
        close(stale)
        XCTAssertTrue(FileManager.default.fileExists(atPath: path))

        let started = start()
        XCTAssertTrue(started.result.isListening, "stale socket 没被接管：\(started.result)")
        XCTAssertTrue(UnixSocketAuthorityLink.ping(path: path, limits: AuthorityLimits()))
    }

    func testAConnectedButSilentSocketCountsAsStale() throws {
        let silent = try UnixSocket.bind(path)
        try UnixSocket.listen(silent)
        defer { close(silent) }

        var limits = AuthorityLimits()
        limits.probeTimeout = 0.2

        XCTAssertFalse(UnixSocketAuthorityLink.ping(path: path, limits: limits),
                       "connect 成功就当成活着，等于把半死进程当活实例")

        let started = start(limits: limits)
        XCTAssertTrue(started.result.isListening, "连上但不回话的 socket 必须判 stale：\(started.result)")
        XCTAssertTrue(UnixSocketAuthorityLink.ping(path: path, limits: limits))
    }

    func testConcurrentStartsHaveExactlyOneOwner() {
        let first = AuthorityListener(path: path, service: NotImplementedAuthorityService(), log: { _ in })
        let second = AuthorityListener(path: path, service: NotImplementedAuthorityService(), log: { _ in })
        listeners.append(contentsOf: [first, second])

        let lock = NSLock()
        var results: [AuthorityListener.StartResult?] = [nil, nil]
        DispatchQueue.concurrentPerform(iterations: 2) { index in
            let result = index == 0 ? first.start() : second.start()
            lock.lock(); results[index] = result; lock.unlock()
        }

        let owners = results.compactMap { $0 }.filter(\.isListening).count
        XCTAssertEqual(owners, 1, "拿到 authority 的必须恰好一个：\(results)")
        XCTAssertTrue(UnixSocketAuthorityLink.ping(path: path, limits: AuthorityLimits()))
    }

    func testStoppingRemovesTheSocketFile() {
        let started = start()
        XCTAssertTrue(started.result.isListening, "\(started.result)")
        started.listener.stop()
        XCTAssertFalse(FileManager.default.fileExists(atPath: path),
                       "正常退出要顺手删掉 socket（SIGKILL 那条路靠 stale 判定兜）")
    }

    func testOversizedRequestIsRejected() throws {
        let started = start()
        XCTAssertTrue(started.result.isListening, "\(started.result)")

        let payload = Data(String(repeating: "a", count: 70 * 1024).utf8)
        let response = try exchange(payload)

        XCTAssertFalse(response.ok)
        XCTAssertEqual(response.error?.code, "invalid_argument")
        XCTAssertEqual(response.error?.message, "request too large")
    }

    func testOversizedResponseBecomesAnError() throws {
        let service = RecordingService()
        service.outcome = .success(json: "{\"blob\":\""
                                   + String(repeating: "x", count: 4 * 1024 * 1024 + 4096) + "\"}")
        let started = start(service)
        XCTAssertTrue(started.result.isListening, "\(started.result)")

        let response = try exchange(AuthorityWire.line(AuthorityWire.Request(id: "big", op: "list_sources")))

        XCTAssertFalse(response.ok, "超过 4 MB 的响应不能发出去")
        XCTAssertEqual(response.error?.code, "internal_error")
        XCTAssertEqual(response.error?.message, "response too large")
        XCTAssertEqual(response.id, "big", "错误响应也要带回原 id，否则客户端认不出这是哪一条")
    }

    func testIdleConnectionIsClosed() throws {
        var limits = AuthorityLimits()
        limits.readIdleTimeout = 0.2
        let started = start(limits: limits)
        XCTAssertTrue(started.result.isListening, "\(started.result)")

        let fd = try UnixSocket.connect(path)
        defer { close(fd) }
        Thread.sleep(forTimeInterval: 0.6)

        XCTAssertThrowsError(try UnixSocket.readLine(fd, maxBytes: 1024,
                                                    deadline: Date().addingTimeInterval(1),
                                                    idleTimeout: 1)) { error in
            XCTAssertEqual((error as? UnixSocketError)?.kind, .closed)
        }
    }

    func testSlowAuthorityTimesOut() throws {
        let service = RecordingService()
        service.delay = 0.6
        var limits = AuthorityLimits()
        limits.requestTimeout = 0.1
        let started = start(service, limits: limits)
        XCTAssertTrue(started.result.isListening, "\(started.result)")

        let response = try exchange(AuthorityWire.line(AuthorityWire.Request(id: "slow", op: "list_sources")),
                                    limits: limits)
        XCTAssertEqual(response.error?.code, "timeout")
        XCTAssertEqual(response.id, "slow")
    }

    func testSlowButWithinBudgetResponseIsNotCutByTheIdleTimeout() throws {
        let service = RecordingService()
        service.delay = 0.6
        var limits = AuthorityLimits()
        limits.requestTimeout = 3
        limits.readIdleTimeout = 0.2
        let started = start(service, limits: limits)
        XCTAssertTrue(started.result.isListening, "\(started.result)")

        let result = UnixSocketAuthorityLink.roundTrip(
            AuthorityWire.Request(id: "slow-ok", op: "list_sources"),
            path: path,
            limits: limits)

        guard case .success(let response) = result else {
            return XCTFail("0.6 秒的响应落在 3 秒预算里，不该判超时：\(result)")
        }
        XCTAssertNil(response.error)
        XCTAssertEqual(response.id, "slow-ok")
    }

    func testAStallAfterTheFirstChunkStillUsesTheIdleTimeout() throws {
        var fds: [Int32] = [-1, -1]
        XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds), 0)
        defer { close(fds[0]); close(fds[1]) }

        try UnixSocket.writeAll(fds[0], Data("abc".utf8))

        let began = Date()
        XCTAssertThrowsError(try UnixSocket.readLine(fds[1],
                                                     maxBytes: 1024,
                                                     deadline: Date().addingTimeInterval(5),
                                                     idleTimeout: 0.2)) { error in
            XCTAssertEqual((error as? UnixSocketError)?.kind, .idleTimeout)
        }
        XCTAssertLessThan(Date().timeIntervalSince(began), 2,
                          "中途停顿只该等 idleTimeout，等满 5 秒预算就是把「半死」当成了「还在算」")
    }

    func testDribbledChunksCannotExtendTheTotalBudget() throws {
        var fds: [Int32] = [-1, -1]
        XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds), 0)
        defer { close(fds[0]); close(fds[1]) }

        let writeFD = fds[0]
        let writer = Thread {
            for _ in 0..<40 {
                guard (try? UnixSocket.writeAll(writeFD, Data("x".utf8))) != nil else { return }
                Thread.sleep(forTimeInterval: 0.1)
            }
        }
        writer.start()

        let began = Date()
        XCTAssertThrowsError(try UnixSocket.readLine(fds[1],
                                                     maxBytes: 1024,
                                                     deadline: Date().addingTimeInterval(0.5),
                                                     idleTimeout: 0.3)) { error in
            XCTAssertEqual((error as? UnixSocketError)?.kind, .idleTimeout,
                           "总预算到了就该报超时，不是慢慢等对方写完")
        }
        XCTAssertLessThan(Date().timeIntervalSince(began), 1.5)
    }

    func testTheRequestIDReachesTheService() throws {
        let service = RecordingService()
        let started = start(service)
        XCTAssertTrue(started.result.isListening, "\(started.result)")

        let response = try exchange(AuthorityWire.line(AuthorityWire.Request(id: "req-7", op: "list_sources")))

        XCTAssertTrue(response.ok)
        XCTAssertEqual(service.jobs.count, 1)
        XCTAssertEqual(service.jobs.first?.id, "req-7", "报文 id 没有交给业务层")
    }

    func testUnknownOperationIsRejectedAsUnknownTool() throws {
        let started = start()
        XCTAssertTrue(started.result.isListening, "\(started.result)")

        let response = try exchange(AuthorityWire.line(AuthorityWire.Request(id: "u", op: "do_the_thing")))
        XCTAssertEqual(response.error?.code, "unknown_tool")
        XCTAssertEqual(response.id, "u")
        XCTAssertEqual(response.v, AuthorityWire.version)
    }

    func testUnreadableRequestIsRejected() throws {
        let started = start()
        XCTAssertTrue(started.result.isListening, "\(started.result)")

        let response = try exchange("this is not json\n")
        XCTAssertEqual(response.error?.code, "invalid_argument")
    }

    func testResponseEchoesTheRequestID() throws {
        let started = start()
        XCTAssertTrue(started.result.isListening, "\(started.result)")

        let response = try exchange(AuthorityWire.line(AuthorityWire.Request(id: "abc-123", op: "list_sources")))
        XCTAssertEqual(response.id, "abc-123")
    }

    func testTheAuthorityReceivesTheRawArguments() throws {
        let service = RecordingService()
        let started = start(service)
        XCTAssertTrue(started.result.isListening, "\(started.result)")

        let request = AuthorityWire.Request(id: "j1", op: "locate",
                                            args: ["query": .string("  年报  "),
                                                   "limit": .int(5),
                                                   "source_ids": .array([.string("src_mac")])])
        _ = try exchange(AuthorityWire.line(request))

        let job = try XCTUnwrap(service.jobs.first)
        XCTAssertEqual(job.op, .locate)
        XCTAssertEqual(job.arguments["query"], .string("  年报  "),
                       "传输层不许 trim：参数语义是 App 的事")
        XCTAssertEqual(job.arguments["source_ids"], .array([.string("src_mac")]),
                       "Agent 点名的来源原样送达，由 App 审")
        XCTAssertEqual(Set(job.arguments.keys), ["query", "limit", "source_ids"])
    }

    func testLinkForwardsTheAuthorityFailureVerbatim() async {
        let service = RecordingService()
        service.outcome = .failure(code: "auth_required", message: "Reconnect the share in FlashFind.")
        let started = start(service)
        XCTAssertTrue(started.result.isListening, "\(started.result)")

        let call = listSourcesCall()
        let outcome = await UnixSocketAuthorityLink(path: path).call(tool: call.tool,
                                                                    arguments: call.arguments)
        XCTAssertEqual(outcome, .failure(code: "auth_required",
                                         message: "Reconnect the share in FlashFind."),
                       "传输层不许改码")
    }
}

private final class RecordingService: AuthorityServing, @unchecked Sendable {

    private let lock = NSLock()
    private var storage: [AuthorityJob] = []

    var outcome: ToolOutcome = .success(json: #"{"ok":true}"#)
    var delay: TimeInterval = 0

    func handle(_ job: AuthorityJob) async -> ToolOutcome {
        if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }

        lock.withLock { storage.append(job) }
        return outcome
    }

    var jobs: [AuthorityJob] { lock.withLock { storage } }
}
