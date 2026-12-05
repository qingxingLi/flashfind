import Foundation

public struct AuthorityJob: Equatable, Sendable {

    public let id: String
    public let op: AuthorityWire.Operation
    public let arguments: [String: AuthorityWire.Value]
    public let history: HistoryContext?

    public init(id: String,
                op: AuthorityWire.Operation,
                arguments: [String: AuthorityWire.Value],
                history: HistoryContext? = nil) {
        self.id = id
        self.op = op
        self.arguments = arguments
        self.history = history
    }

    public var owner: SearchOwner { MCPOwner.owner(requestID: id) }
}

public protocol AuthorityServing: Sendable {
    func handle(_ job: AuthorityJob) async -> ToolOutcome
}

public struct NotImplementedAuthorityService: AuthorityServing {

    public static let code = "internal_error"
    public static let message = "This search operation is not available in this build of FlashFind yet."

    public init() {}

    public func handle(_ job: AuthorityJob) async -> ToolOutcome {
        .failure(code: Self.code, message: Self.message)
    }
}
