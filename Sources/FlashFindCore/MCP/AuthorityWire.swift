import Foundation

public enum AuthorityWire {

    public static let version = 1

    public enum Operation: String, Equatable, Sendable, CaseIterable {
        case ping
        case listSources = "list_sources"
        case locate
        case locateMany = "locate_many"
        case search
        case getMetadata = "get_metadata"
        case recent
    }

    public enum ResponseKey {
        public static let sources = "sources"
        public static let sourceID = "source_id"
        public static let name = "name"

        public static let hasProvider = "has_provider"

        public static let pathRootKind = "path_root_kind"
        public static let results = "results"
        public static let fileID = "file_id"
        public static let relativePath = "relative_path"
        public static let kind = "kind"
        public static let score = "score"
        public static let reasons = "reasons"
        public static let truncated = "truncated"
        public static let limitApplied = "limit_applied"
        public static let warnings = "warnings"

        public static let queries = "queries"

        public static let query = "query"

        public static let sizeBytes = "size_bytes"

        public static let modified = "modified"

        public static let lastSeen = "last_seen"
    }

    public enum Value: Equatable, Sendable {
        case string(String)
        case int(Int)
        case double(Double)
        case bool(Bool)
        case null
        case array([Value])
        case object([String: Value])

        public var stringValue: String? {
            if case .string(let text) = self { return text }
            return nil
        }

        public var intValue: Int? {
            if case .int(let number) = self { return number }
            return nil
        }

        public var arrayValue: [Value]? {
            if case .array(let items) = self { return items }
            return nil
        }
    }

    public struct Request: Equatable, Sendable {
        public var v: Int
        public var id: String
        public var op: String
        public var args: [String: Value]

        public var context: HistoryContext?

        public init(v: Int = AuthorityWire.version,
                    id: String,
                    op: String,
                    args: [String: Value] = [:],
                    context: HistoryContext? = nil) {
            self.v = v
            self.id = id
            self.op = op
            self.args = args
            self.context = context
        }

        public var operation: Operation? { Operation(rawValue: op) }
    }

    public struct Failure: Error, Equatable, Sendable {
        public var code: String
        public var message: String

        public init(code: String, message: String) {
            self.code = code
            self.message = message
        }
    }

    public struct Response: Equatable, Sendable {
        public var v: Int
        public var id: String
        public var ok: Bool
        public var result: Value?
        public var error: Failure?
        public var warnings: [String]?

        public init(v: Int = AuthorityWire.version,
                    id: String,
                    ok: Bool,
                    result: Value? = nil,
                    error: Failure? = nil,
                    warnings: [String]? = nil) {
            self.v = v
            self.id = id
            self.ok = ok
            self.result = result
            self.error = error
            self.warnings = warnings
        }
    }
}

extension AuthorityWire.Value: Codable {

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null; return }

        if let value = try? container.decode(Bool.self) { self = .bool(value); return }
        if let value = try? container.decode(Int.self) { self = .int(value); return }
        if let value = try? container.decode(Double.self) { self = .double(value); return }
        if let value = try? container.decode(String.self) { self = .string(value); return }
        if let value = try? container.decode([AuthorityWire.Value].self) { self = .array(value); return }
        if let value = try? container.decode([String: AuthorityWire.Value].self) { self = .object(value); return }
        throw DecodingError.dataCorruptedError(in: container,
                                               debugDescription: "Unsupported JSON value")
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let text): try container.encode(text)
        case .int(let number): try container.encode(number)
        case .double(let number): try container.encode(number)
        case .bool(let flag): try container.encode(flag)
        case .null: try container.encodeNil()
        case .array(let items): try container.encode(items)
        case .object(let fields): try container.encode(fields)
        }
    }
}

extension AuthorityWire.Request: Codable {

    private enum CodingKeys: String, CodingKey {
        case v, id, op, args, context
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.v = try container.decode(Int.self, forKey: .v)
        self.id = try container.decode(String.self, forKey: .id)
        self.op = try container.decode(String.self, forKey: .op)
        self.args = try container.decodeIfPresent([String: AuthorityWire.Value].self, forKey: .args) ?? [:]

        self.context = (try? container.decodeIfPresent(HistoryContext.self, forKey: .context))?.clamped
    }
}

extension AuthorityWire.Failure: Codable {}

extension AuthorityWire.Response: Codable {

    private enum CodingKeys: String, CodingKey {
        case v, id, ok, result, error, warnings
    }
}

extension AuthorityWire {

    public static func line<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()

        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(value)
        data.append(0x0A)
        return data
    }

    public static func decodeRequest(_ data: Data) throws -> Request {
        try JSONDecoder().decode(Request.self, from: data)
    }

    public static func decodeResponse(_ data: Data) throws -> Response {
        try JSONDecoder().decode(Response.self, from: data)
    }

    public static func value(fromJSON text: String) throws -> Value {
        try JSONDecoder().decode(Value.self, from: Data(text.utf8))
    }

    public static func jsonString(_ value: Value) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }
}

extension AuthorityWire {

    public static func request(tool: String,
                               arguments: ToolArguments,
                               id: String = UUID().uuidString,
                               context: HistoryContext? = nil) -> Request {
        Request(id: id, op: tool, args: self.arguments(from: arguments), context: context)
    }

    public static func arguments(from arguments: ToolArguments) -> [String: Value] {
        var args: [String: Value] = [:]
        for (name, argument) in arguments.values {
            args[name] = value(from: argument)
        }
        return args
    }

    public static func toolArguments(from args: [String: Value]) -> ToolArguments {
        var values: [String: ToolArgument] = [:]
        for (name, value) in args {
            values[name] = toolArgument(from: value)
        }
        return ToolArguments(values)
    }

    static func value(from argument: ToolArgument) -> Value {
        switch argument {
        case .string(let text):        return .string(text)
        case .integer(let number):     return .int(number)
        case .stringArray(let values): return .array(values.map { .string($0) })
        case .unsupported:             return .null
        }
    }

    static func toolArgument(from value: Value) -> ToolArgument {
        switch value {
        case .string(let text):
            return .string(text)
        case .int(let number):
            return .integer(number)
        case .array(let items):
            var strings: [String] = []
            for item in items {
                guard case .string(let text) = item else { return .unsupported }
                strings.append(text)
            }
            return .stringArray(strings)
        case .double, .bool, .null, .object:
            return .unsupported
        }
    }

    public static func pingRequest(id: String = UUID().uuidString) -> Request {
        Request(id: id, op: Operation.ping.rawValue)
    }

    public static func pong(id: String) -> Response {
        Response(id: id, ok: true, result: .object(["pong": .bool(true)]))
    }

    public static func isPong(_ response: Response) -> Bool {
        guard response.ok, case .object(let fields)? = response.result else { return false }
        if case .bool(true)? = fields["pong"] { return true }
        return false
    }

    public static func failure(id: String, code: String, message: String) -> Response {
        Response(id: id, ok: false, error: Failure(code: code, message: message))
    }
}
