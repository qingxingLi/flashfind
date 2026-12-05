import Foundation

public enum FileKind: String, Equatable, Sendable, CaseIterable {
    case file
    case folder
}

public enum ToolValueKind: String, Equatable, Sendable {
    case string
    case integer
    case stringArray
}

public enum ToolDefault: Equatable, Sendable {
    case integer(Int)
}

public struct ToolParameter: Equatable, Sendable {

    public let name: String
    public let kind: ToolValueKind
    public let isRequired: Bool

    public let summary: String

    public let allowedValues: [String]?

    public let minimum: Int?
    public let maximum: Int?

    public let minItems: Int?
    public let maxItems: Int?
    public let defaultValue: ToolDefault?

    public init(name: String,
                kind: ToolValueKind,
                isRequired: Bool = false,
                summary: String,
                allowedValues: [String]? = nil,
                minimum: Int? = nil,
                maximum: Int? = nil,
                minItems: Int? = nil,
                maxItems: Int? = nil,
                defaultValue: ToolDefault? = nil) {
        self.name = name
        self.kind = kind
        self.isRequired = isRequired
        self.summary = summary
        self.allowedValues = allowedValues
        self.minimum = minimum
        self.maximum = maximum
        self.minItems = minItems
        self.maxItems = maxItems
        self.defaultValue = defaultValue
    }
}

public struct ToolSchema: Equatable, Sendable {

    public let name: String

    public let summary: String
    public let parameters: [ToolParameter]

    public init(name: String, summary: String, parameters: [ToolParameter]) {
        self.name = name
        self.summary = summary
        self.parameters = parameters
    }

    public var requiredNames: [String] {
        parameters.filter(\.isRequired).map(\.name)
    }

    public func parameter(named name: String) -> ToolParameter? {
        parameters.first { $0.name == name }
    }
}

public struct LimitApplication: Equatable, Sendable {

    public let applied: Int

    public let wasClamped: Bool

    public init(applied: Int, wasClamped: Bool) {
        self.applied = applied
        self.wasClamped = wasClamped
    }
}

public enum LimitOutcome: Equatable, Sendable {
    case applied(LimitApplication)
    case invalid
}

public struct LimitRange: Equatable, Sendable {

    public let defaultValue: Int
    public let maximum: Int

    public init(defaultValue: Int, maximum: Int) {
        self.defaultValue = defaultValue
        self.maximum = maximum
    }

    public func apply(_ requested: Int?) -> LimitOutcome {
        guard let requested else {
            return .applied(LimitApplication(applied: defaultValue, wasClamped: false))
        }

        guard requested > 0 else { return .invalid }
        if requested > maximum {
            return .applied(LimitApplication(applied: maximum, wasClamped: true))
        }
        return .applied(LimitApplication(applied: requested, wasClamped: false))
    }

    public static func forTool(_ name: String) -> LimitRange? {
        switch name {
        case "locate":      return locate
        case "locate_many": return locateMany
        case "search":      return search
        case "recent":      return recent
        default:            return nil
        }
    }

    public static let locate = LimitRange(defaultValue: 5, maximum: 20)
    public static let locateMany = LimitRange(defaultValue: 3, maximum: 5)
    public static let search = LimitRange(defaultValue: 10, maximum: 50)
    public static let recent = LimitRange(defaultValue: 5, maximum: 20)
}

public enum ToolCatalog {

    public static let all: [ToolSchema] = [
        ToolSchema(
            name: "list_sources",
            summary: "List the file sources (this Mac and NAS shares) that the user has authorized for AI access. "
                   + "Call this first to learn which source_id values you may pass to the other tools. "
                   + "Each source reports has_provider (whether a search provider is attached right now) and "
                   + "path_root_kind (which root relative_path is measured from). has_provider is NOT a "
                   + "connectivity check: a listed source can still fail when searched. relative_path is "
                   + "never an absolute path; compare paths only together with source_id. "
                   + "When a search returns warnings, relay them to the user verbatim and act by code: "
                   + "source_unavailable = ask the user to open FlashFind and reconnect that source; "
                   + "auth_required = ask the user to sign in again in FlashFind settings; "
                   + "timeout = retry once or narrow the query; source_denied = ask the user to allow "
                   + "that source in the AI settings. Never fall back to scanning the filesystem "
                   + "with shell commands.",
            parameters: []),

        ToolSchema(
            name: "locate",
            summary: "Find the one file the user most likely means. Strong ranking, few results, each with a "
                   + "ranking score and reasons. Matching is by keywords in file names and paths ONLY: file "
                   + "contents are never read and semantic meaning is never inferred. Pass short keywords, "
                   + "not a full descriptive sentence. Never pass a file path: identity is a keyword query "
                   + "or a file_id. A score of 0 with empty reasons means there was no match at all, so do "
                   + "not report those rows as found; try search with simpler words instead.",
            parameters: [
                ToolParameter(name: "query", kind: .string, isRequired: true,
                              summary: "One to three short keywords taken from the file name. "
                                     + "Do not pass a full descriptive sentence, it will not match. "
                                     + "Must not be empty."),
                ToolParameter(name: "source_ids", kind: .stringArray,
                              summary: "Restrict the search to these source_id values from list_sources. "
                                     + "Omit to search every authorized source."),
                ToolParameter(name: "kind", kind: .string,
                              summary: "Restrict results to 'file' or 'folder'. Omit to match both.",
                              allowedValues: FileKind.allCases.map(\.rawValue)),
                ToolParameter(name: "modified_after", kind: .string,
                              summary: "Only return items modified at or after this instant, as an ISO 8601 "
                                     + "timestamp such as 2026-10-01T00:00:00+08:00."),
                limitParameter(.locate, summary: "How many results to return. Defaults to 5.")
            ]),

        ToolSchema(
            name: "locate_many",
            summary: "Find several distinct files in one call, one query per file the user asked for. "
                   + "Use it when a single turn names a list of documents; use locate when only one file is "
                   + "meant. Every query must be short keywords, not a descriptive sentence: only file names "
                   + "and paths are matched, never file contents.",
            parameters: [
                ToolParameter(name: "queries", kind: .stringArray, isRequired: true,
                              summary: "One short keyword query per requested file, between 1 and 5 items. "
                                     + "Do not use full sentences.",
                              minItems: 1, maxItems: 5),
                limitParameter(.locateMany, name: "per_query_limit",
                               summary: "How many results to keep per query. Defaults to 3."),
                ToolParameter(name: "source_ids", kind: .stringArray,
                              summary: "Restrict every query to these source_id values. "
                                     + "Omit to search every authorized source.")
            ]),

        ToolSchema(
            name: "search",
            summary: "Search broadly by file name and path keywords. Wider matching and more results than "
                   + "locate, without history ranking. Use it FIRST when the user describes a file in a "
                   + "sentence or the file name is poorly chosen, to discover which files exist; then "
                   + "narrow down with locate or get_metadata. File contents are never searched.",
            parameters: [
                ToolParameter(name: "query", kind: .string, isRequired: true,
                              summary: "Words to match against file names and paths only. "
                                     + "File contents are never searched. Must not be empty."),
                ToolParameter(name: "source_ids", kind: .stringArray,
                              summary: "Restrict the search to these source_id values. "
                                     + "Omit to search every authorized source."),
                limitParameter(.search, summary: "How many results to return. Defaults to 10.")
            ]),

        ToolSchema(
            name: "get_metadata",

            summary: "Return the current metadata for one file: size, kind and modification time. "
                   + "Use it only after a file_id came back from locate, locate_many or search. "
                   + "size_bytes and modified are omitted (null) when the device does not report them.",
            parameters: [
                ToolParameter(name: "file_id", kind: .string, isRequired: true,
                              summary: "An id returned by another FlashFind tool. Do not invent or edit it.")
            ]),

        ToolSchema(
            name: "recent",
            summary: "List files that AI tools have recently seen through FlashFind. "
                   + "Use it for references such as 'the report from yesterday' or 'the file we just looked at'.",
            parameters: [
                limitParameter(.recent, summary: "How many results to return. Defaults to 5."),
                ToolParameter(name: "source_ids", kind: .stringArray,
                              summary: "Restrict the results to these source_id values. "
                                     + "Omit to keep every authorized source."),
                ToolParameter(name: "within_days", kind: .integer,
                              summary: "Only return files seen within this many days. Omit for no time limit.",
                              minimum: 1)
            ])
    ]

    private static func limitParameter(_ range: LimitRange,
                                       name: String = "limit",
                                       summary: String) -> ToolParameter {
        ToolParameter(name: name, kind: .integer, summary: summary, minimum: 1,
                      maximum: range.maximum, defaultValue: .integer(range.defaultValue))
    }

    private static let byName: [String: ToolSchema] =
        Dictionary(uniqueKeysWithValues: all.map { ($0.name, $0) })

    public static func schema(named name: String) -> ToolSchema? {
        byName[name]
    }
}
