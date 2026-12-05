import Foundation

public enum ToolArgument: Equatable, Sendable {
    case string(String)
    case integer(Int)
    case stringArray([String])

    case unsupported
}

public struct ToolArguments: Equatable, Sendable, ExpressibleByDictionaryLiteral {

    public let values: [String: ToolArgument]

    public init(_ values: [String: ToolArgument] = [:]) {
        self.values = values
    }

    public init(dictionaryLiteral elements: (String, ToolArgument)...) {
        var values: [String: ToolArgument] = [:]
        for (name, value) in elements { values[name] = value }
        self.init(values)
    }

    public subscript(name: String) -> ToolArgument? { values[name] }

    public var providedNames: Set<String> { Set(values.keys) }
}

public struct PermissionFacts: Equatable, Sendable {

    public let mcpEnabled: Bool

    public let allowedSources: Set<String>

    public let existing: Set<String>

    public init(mcpEnabled: Bool, allowedSources: Set<String>, existing: Set<String>) {
        self.mcpEnabled = mcpEnabled
        self.allowedSources = allowedSources
        self.existing = existing
    }
}

public struct AuthorizationScope: Equatable, Sendable {

    public let sourceIDs: [String]

    public let warnings: [String]

    public init?(granting decision: PermissionDecision) {
        guard case .allow(let sources, let warnings) = decision, !sources.isEmpty else { return nil }
        self.sourceIDs = sources
        self.warnings = warnings
    }
}

public enum ToolCall: Equatable, Sendable {

    case listSources
    case locate(query: String, kind: FileKind?, modifiedAfter: Date?, limit: LimitApplication)
    case locateMany(queries: [String], perQueryLimit: LimitApplication)
    case search(query: String, limit: LimitApplication)
    case getMetadata(fileID: FileID)
    case recent(withinDays: Int?, limit: LimitApplication)

    public var toolName: String {
        switch self {
        case .listSources: return "list_sources"
        case .locate:      return "locate"
        case .locateMany:  return "locate_many"
        case .search:      return "search"
        case .getMetadata: return "get_metadata"
        case .recent:      return "recent"
        }
    }

    public var limit: LimitApplication? {
        switch self {
        case .listSources, .getMetadata:      return nil
        case .locate(_, _, _, let limit):     return limit
        case .locateMany(_, let limit):       return limit
        case .search(_, let limit):           return limit
        case .recent(_, let limit):           return limit
        }
    }
}

public struct AuthorityRequest: Equatable, Sendable {

    public let call: ToolCall
    public let scope: AuthorizationScope

    public init(call: ToolCall, scope: AuthorizationScope) {
        self.call = call
        self.scope = scope
    }

    public var tool: String { call.toolName }

}

public enum ToolRoutingError: Equatable, Sendable {

    case unknownTool(name: String)

    case invalidArgument(argument: String, message: String)

    case permissionDenied(code: PermissionDenial, message: String)

    case internalFailure

    public var code: String {
        switch self {
        case .unknownTool:                  return "unknown_tool"
        case .invalidArgument:              return "invalid_argument"
        case .permissionDenied(let code, _): return code.rawValue
        case .internalFailure:              return "internal_error"
        }
    }

    public var message: String {
        switch self {
        case .unknownTool(let name):
            return "Unknown tool '\(name)'. Call tools/list to see the available tools."
        case .invalidArgument(_, let message):
            return message
        case .permissionDenied(_, let message):
            return message
        case .internalFailure:
            return "FlashFind could not complete this request. Retry once; if it persists, ask the user to restart FlashFind."
        }
    }

    public var argumentName: String? {
        if case .invalidArgument(let argument, _) = self { return argument }
        return nil
    }
}

public enum ToolRoutingResult: Equatable, Sendable {

    case routed(AuthorityRequest)
    case failed(ToolRoutingError)

    public var request: AuthorityRequest? {
        if case .routed(let request) = self { return request }
        return nil
    }

    public var failure: ToolRoutingError? {
        if case .failed(let error) = self { return error }
        return nil
    }
}

public enum ToolRouter {

    public static func route(tool: String,
                             arguments: ToolArguments,
                             permission: PermissionFacts) -> ToolRoutingResult {

        guard let schema = ToolCatalog.schema(named: tool) else {
            return .failed(.unknownTool(name: tool))
        }

        let declared = Set(schema.parameters.map(\.name))
        if let unexpected = arguments.providedNames.subtracting(declared).sorted().first {
            return .failed(.invalidArgument(
                argument: unexpected,
                message: "Unknown argument '\(unexpected)'. Call tools/list to see the accepted arguments."))
        }

        do {
            let call = try toolCall(for: schema, arguments: arguments)

            let decision = PermissionPolicy.decision(mcpEnabled: permission.mcpEnabled,
                                                     allowedSources: permission.allowedSources,
                                                     requested: try sourceIDs(arguments),
                                                     existing: permission.existing)
            guard let scope = AuthorizationScope(granting: decision) else {
                if case .deny(let code, let message) = decision {
                    return .failed(.permissionDenied(code: code, message: message))
                }

                return .failed(.permissionDenied(code: .sourceDenied,
                                                 message: PermissionPolicy.nothingUsableMessage))
            }
            return .routed(AuthorityRequest(call: call, scope: scope))
        } catch let error as InvalidArgument {
            return .failed(.invalidArgument(argument: error.argument, message: error.message))
        } catch {
            return .failed(.internalFailure)
        }
    }

    private static func toolCall(for schema: ToolSchema,
                                 arguments: ToolArguments) throws -> ToolCall {
        switch schema.name {
        case "list_sources":
            return .listSources

        case "locate":
            return .locate(query: try query(arguments),
                           kind: try fileKind(arguments),
                           modifiedAfter: try date(arguments, "modified_after", schema: schema),
                           limit: try limit(arguments, schema: schema))

        case "locate_many":
            return .locateMany(queries: try queries(arguments, schema: schema),
                               perQueryLimit: try limit(arguments, schema: schema))

        case "search":
            return .search(query: try query(arguments),
                           limit: try limit(arguments, schema: schema))

        case "get_metadata":
            return .getMetadata(fileID: try fileID(arguments))

        case "recent":
            return .recent(withinDays: try optionalInteger(arguments, "within_days", schema: schema),
                           limit: try limit(arguments, schema: schema))

        default:

            throw InvalidArgument(argument: schema.name, message: "Unknown tool '\(schema.name)'.")
        }
    }

    private struct InvalidArgument: Error {
        let argument: String
        let message: String
    }

    private static func query(_ arguments: ToolArguments) throws -> String {
        guard let raw = arguments["query"] else {
            throw InvalidArgument(argument: "query", message: "Missing required argument 'query'.")
        }
        guard case .string(let value) = raw else {
            throw InvalidArgument(argument: "query", message: "query must be a string.")
        }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw InvalidArgument(argument: "query", message: "query must not be empty.")
        }
        return trimmed
    }

    private static func fileKind(_ arguments: ToolArguments) throws -> FileKind? {
        guard let raw = arguments["kind"] else { return nil }
        guard case .string(let value) = raw else {
            throw InvalidArgument(argument: "kind", message: "kind must be a string.")
        }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let kind = FileKind(rawValue: trimmed) else {
            throw InvalidArgument(argument: "kind",
                                  message: "kind must be one of: "
                                         + FileKind.allCases.map(\.rawValue).joined(separator: ", ") + ".")
        }
        return kind
    }

    private static func limit(_ arguments: ToolArguments, schema: ToolSchema) throws -> LimitApplication {
        guard let name = limitParameterName(in: schema),
              let range = LimitRange.forTool(schema.name) else {

            throw InvalidArgument(argument: schema.name, message: "\(schema.name) takes no limit.")
        }
        var requested: Int?
        if let raw = arguments[name] {
            guard case .integer(let value) = raw else {
                throw InvalidArgument(argument: name, message: "\(name) must be an integer.")
            }
            requested = value
        }
        switch range.apply(requested) {
        case .applied(let application):
            return application
        case .invalid:
            throw InvalidArgument(argument: name, message: "\(name) must be greater than 0.")
        }
    }

    private static func limitParameterName(in schema: ToolSchema) -> String? {
        schema.parameters.first { $0.kind == .integer && $0.defaultValue != nil }?.name
    }

    private static func optionalInteger(_ arguments: ToolArguments,
                                        _ name: String,
                                        schema: ToolSchema) throws -> Int? {
        guard let raw = arguments[name] else { return nil }
        guard case .integer(let value) = raw else {
            throw InvalidArgument(argument: name, message: "\(name) must be an integer.")
        }
        if let minimum = schema.parameter(named: name)?.minimum, value < minimum {
            throw InvalidArgument(argument: name, message: "\(name) must be at least \(minimum).")
        }
        if let maximum = schema.parameter(named: name)?.maximum, value > maximum {
            throw InvalidArgument(argument: name, message: "\(name) must be at most \(maximum).")
        }
        return value
    }

    private static func queries(_ arguments: ToolArguments, schema: ToolSchema) throws -> [String] {
        guard let parameter = schema.parameter(named: "queries") else {
            throw InvalidArgument(argument: "queries", message: "queries is not accepted by \(schema.name).")
        }
        guard let raw = arguments["queries"] else {
            throw InvalidArgument(argument: "queries", message: "Missing required argument 'queries'.")
        }
        guard case .stringArray(let values) = raw else {
            throw InvalidArgument(argument: "queries", message: "queries must be an array of strings.")
        }
        if let minimum = parameter.minItems, values.count < minimum {
            throw InvalidArgument(argument: "queries",
                                  message: "queries must contain at least \(minimum) item(s).")
        }
        if let maximum = parameter.maxItems, values.count > maximum {
            throw InvalidArgument(argument: "queries",
                                  message: "queries must contain at most \(maximum) items.")
        }
        let trimmed = values.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard trimmed.allSatisfy({ !$0.isEmpty }) else {
            throw InvalidArgument(argument: "queries", message: "queries must not contain empty strings.")
        }
        return trimmed
    }

    private static func sourceIDs(_ arguments: ToolArguments) throws -> [String]? {
        guard let raw = arguments["source_ids"] else { return nil }
        guard case .stringArray(let values) = raw else {
            throw InvalidArgument(argument: "source_ids",
                                  message: "source_ids must be an array of source_id strings. "
                                         + "Omit it to search every authorized source.")
        }
        let trimmed = values.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard trimmed.allSatisfy({ !$0.isEmpty }) else {
            throw InvalidArgument(argument: "source_ids",
                                  message: "source_ids must not contain empty ids.")
        }

        return trimmed
    }

    private static func fileID(_ arguments: ToolArguments) throws -> FileID {
        guard let raw = arguments["file_id"] else {
            throw InvalidArgument(argument: "file_id", message: "Missing required argument 'file_id'.")
        }
        guard case .string(let value) = raw else {
            throw InvalidArgument(argument: "file_id", message: "file_id must be a string.")
        }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let id = FileID.parse(trimmed) else {
            throw InvalidArgument(argument: "file_id",
                                  message: "file_id must be an id returned by another FlashFind tool. "
                                         + "Do not invent or edit it.")
        }
        return id
    }

    private static func date(_ arguments: ToolArguments,
                             _ name: String,
                             schema: ToolSchema) throws -> Date? {
        guard let raw = arguments[name] else { return nil }
        guard case .string(let value) = raw else {
            throw InvalidArgument(argument: name, message: "\(name) must be an ISO 8601 timestamp string.")
        }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsed = iso8601WithZone.date(from: trimmed) ?? iso8601WithZoneAndFraction.date(from: trimmed)
        guard let parsed else {
            throw InvalidArgument(argument: name,
                                  message: "\(name) must be an ISO 8601 timestamp with a time zone, "
                                         + "such as 2026-10-01T00:00:00+08:00.")
        }
        return parsed
    }

    private static let iso8601WithZone: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    private static let iso8601WithZoneAndFraction: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
}
