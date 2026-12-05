import Foundation

public protocol AuthorityLink: Sendable {

    func call(tool: String, arguments: ToolArguments, context: HistoryContext?) async -> ToolOutcome
}

public enum ToolOutcome: Equatable, Sendable {

    case success(json: String)

    case failure(code: String, message: String)
}
