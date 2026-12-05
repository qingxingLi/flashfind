import Foundation

public enum AuthoritySocketPath {

    public static let directoryName = "ipc"
    public static let fileName = "mcp.sock"

    public static let trialFileName = "mcp-trial.sock"

    public static func standard(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                                trial: Bool = false) -> String {
        home.appendingPathComponent("Library/Application Support/FlashFind2")
            .appendingPathComponent(directoryName, isDirectory: true)
            .appendingPathComponent(trial ? trialFileName : fileName)
            .path
    }

    public static var current: String { standard(trial: AppIdentity.isTrial) }

    public static func directory(of socketPath: String) -> String {
        (socketPath as NSString).deletingLastPathComponent
    }
}

public struct UnixSocketAuthorityLink: AuthorityLink {

    public static let appUnavailableCode = "flashfind_app_unavailable"
    public static let appUnavailableMessage = "FlashFind is not running. Open FlashFind and try again."

    public static let timeoutCode = "timeout"
    public static let timeoutMessage = "FlashFind did not answer in time. Try again."

    public static let internalCode = "internal_error"

    public let path: String
    public let limits: AuthorityLimits

    public init(path: String = AuthoritySocketPath.standard(),
                limits: AuthorityLimits = AuthorityLimits()) {
        self.path = path
        self.limits = limits
    }

    private static let ioQueue = DispatchQueue(label: "flashfind.authority.link.io",
                                               qos: .userInitiated,
                                               attributes: .concurrent)

    public func call(tool: String,
                     arguments: ToolArguments,
                     context: HistoryContext? = nil) async -> ToolOutcome {
        let wire = AuthorityWire.request(tool: tool, arguments: arguments, context: context)
        let path = self.path
        let limits = self.limits
        return await withCheckedContinuation { (continuation: CheckedContinuation<ToolOutcome, Never>) in
            Self.ioQueue.async {
                continuation.resume(returning: UnixSocketAuthorityLink.outcome(
                    UnixSocketAuthorityLink.roundTrip(wire, path: path, limits: limits)))
            }
        }
    }

    public static func roundTrip(_ request: AuthorityWire.Request,
                                 path: String,
                                 limits: AuthorityLimits)
        -> Result<AuthorityWire.Response, AuthorityWire.Failure> {

        let deadline = Date().addingTimeInterval(limits.requestTimeout)

        let payload: Data
        do {
            payload = try AuthorityWire.line(request)
        } catch {

            return .failure(.init(code: internalCode,
                                  message: "FlashFind could not encode the request."))
        }

        if payload.count > limits.maxRequestBytes {
            return .failure(.init(code: "invalid_argument", message: "request too large"))
        }

        let fd: Int32
        do {
            fd = try UnixSocket.connect(path)
        } catch let error as UnixSocketError where error.meansNobodyIsListening {
            return .failure(.init(code: appUnavailableCode, message: appUnavailableMessage))
        } catch {
            return .failure(.init(code: internalCode,
                                  message: "FlashFind could not open its local connection."))
        }
        defer { close(fd) }

        do {
            try UnixSocket.writeAll(fd, payload)
        } catch {

            return .failure(.init(code: appUnavailableCode, message: appUnavailableMessage))
        }

        _ = shutdown(fd, SHUT_WR)

        do {
            let data = try UnixSocket.readLine(fd,
                                               maxBytes: limits.maxResponseBytes,
                                               deadline: deadline,
                                               idleTimeout: limits.readIdleTimeout)
            let response = try AuthorityWire.decodeResponse(data)

            guard response.v == AuthorityWire.version else {
                return .failure(.init(code: internalCode,
                                      message: "FlashFind speaks a different local protocol version."))
            }
            guard response.id == request.id else {
                return .failure(.init(code: internalCode,
                                      message: "FlashFind answered a different request."))
            }
            return .success(response)

        } catch let error as UnixSocketError {
            switch error.kind {
            case .tooLarge:
                return .failure(.init(code: internalCode, message: "response too large"))
            case .idleTimeout:
                return .failure(.init(code: timeoutCode, message: timeoutMessage))
            case .system:

                return .failure(.init(code: appUnavailableCode, message: appUnavailableMessage))
            case .closed:

                return .failure(.init(code: internalCode,
                                      message: "FlashFind closed the connection without answering."))
            case .pathTooLong:
                return .failure(.init(code: internalCode,
                                      message: "FlashFind could not reach the helper: the socket path is too long."))
            }
        } catch {
            return .failure(.init(code: internalCode,
                                  message: "FlashFind could not read the answer."))
        }
    }

    public static func outcome(_ result: Result<AuthorityWire.Response, AuthorityWire.Failure>) -> ToolOutcome {
        switch result {
        case .failure(let failure):
            return .failure(code: failure.code, message: failure.message)

        case .success(let response):
            guard response.ok else {
                let failure = response.error
                    ?? .init(code: internalCode,
                             message: "FlashFind reported a failure without a reason.")
                return .failure(code: failure.code, message: failure.message)
            }
            guard let value = response.result,
                  let text = try? AuthorityWire.jsonString(value) else {

                return .failure(code: internalCode,
                                message: "FlashFind returned an empty result.")
            }
            return .success(json: text)
        }
    }

    public static func ping(path: String, limits: AuthorityLimits) -> Bool {
        let probe = AuthorityLimits(maxRequestBytes: limits.maxRequestBytes,
                                    maxResponseBytes: 8 * 1024,
                                    readIdleTimeout: limits.probeTimeout,
                                    requestTimeout: limits.probeTimeout,
                                    probeTimeout: limits.probeTimeout)
        guard case .success(let response) = roundTrip(AuthorityWire.pingRequest(), path: path, limits: probe) else {
            return false
        }
        return AuthorityWire.isPong(response)
    }
}
