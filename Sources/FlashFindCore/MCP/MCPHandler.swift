import Foundation
import MCP

public struct MCPHandler: Sendable {

    public static let serverName = "flashfind"

    public static var serverVersion: String { AppVersion.machineReadable }

    public static let instructions =
        "FlashFind searches files on this Mac and on the user's NAS shares. "
        + "Call list_sources first to learn which source_id values are authorized, "
        + "then pass those ids to the other tools."

    private let link: any AuthorityLink

    private let history: HistoryContextSource

    public init(link: any AuthorityLink, history: HistoryContextSource = HistoryContextSource()) {
        self.link = link
        self.history = history
    }

    public func noteClient(name: String?, version: String?) {
        history.noteClient(name: name, version: version)
    }

    public static var tools: [MCP.Tool] { ToolCatalog.all.map(tool(from:)) }

    public func listTools() -> ListTools.Result {

        ListTools.Result(tools: Self.tools)
    }

    public func callTool(_ parameters: CallTool.Parameters) async -> CallTool.Result {

        let outcome = await link.call(tool: parameters.name,
                                      arguments: Self.arguments(from: parameters.arguments),
                                      context: history.current())

        switch outcome {
        case .success(let json):
            return Self.success(json)
        case .failure(let code, let message):

            return Self.failure(code: code, message: message)
        }
    }

    static func arguments(from raw: [String: Value]?) -> ToolArguments {
        guard let raw else { return ToolArguments() }
        var values: [String: ToolArgument] = [:]
        for (name, value) in raw { values[name] = argument(from: value) }
        return ToolArguments(values)
    }

    private static func argument(from value: Value) -> ToolArgument {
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
        case .bool, .double, .null, .object, .data:

            return .unsupported
        }
    }

    private static func success(_ json: String) -> CallTool.Result {

        CallTool.Result(content: [text(json)], isError: false)
    }

    private static func failure(code: String, message: String) -> CallTool.Result {
        CallTool.Result(content: [text(failureBody(code: code, message: message))], isError: true)
    }

    private static func text(_ value: String) -> MCP.Tool.Content {
        .text(text: value, annotations: nil, _meta: nil)
    }

    static func failureBody(code: String, message: String) -> String {
        struct Body: Encodable {
            let code: String
            let message: String
            let ok: Bool
        }
        let encoder = JSONEncoder()

        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let body = Body(code: code, message: message, ok: false)

        guard let data = try? encoder.encode(body) else {
            return #"{"code":"internal_error","message":"FlashFind could not describe this failure.","ok":false}"#
        }
        return String(decoding: data, as: UTF8.self)
    }

    static func tool(from schema: ToolSchema) -> MCP.Tool {
        var properties: [String: Value] = [:]
        for parameter in schema.parameters {
            properties[parameter.name] = schemaValue(for: parameter)
        }
        let input: [String: Value] = [
            "type": .string("object"),
            "properties": .object(properties),

            "additionalProperties": .bool(false),

            "required": .array(schema.requiredNames.map { .string($0) })
        ]
        return MCP.Tool(name: schema.name,
                        description: schema.summary,
                        inputSchema: .object(input))
    }

    static func schemaValue(for parameter: ToolParameter) -> Value {
        var object: [String: Value] = ["description": .string(parameter.summary)]
        switch parameter.kind {
        case .string:
            object["type"] = .string("string")
            if let allowed = parameter.allowedValues {
                object["enum"] = .array(allowed.map { .string($0) })
            }
        case .integer:
            object["type"] = .string("integer")
            if let minimum = parameter.minimum { object["minimum"] = .int(minimum) }
            if let maximum = parameter.maximum { object["maximum"] = .int(maximum) }
            if case .integer(let fallback)? = parameter.defaultValue {
                object["default"] = .int(fallback)
            }
        case .stringArray:
            object["type"] = .string("array")
            object["items"] = .object(["type": .string("string")])
            if let minimum = parameter.minItems { object["minItems"] = .int(minimum) }
            if let maximum = parameter.maxItems { object["maxItems"] = .int(maximum) }
        }
        return .object(object)
    }
}
