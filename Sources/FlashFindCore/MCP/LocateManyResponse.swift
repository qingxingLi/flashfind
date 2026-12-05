import Foundation

public struct LocateManyGroup: Equatable, Sendable {

    public let query: String

    public let response: LocateResponse

    public init(query: String, response: LocateResponse) {
        self.query = query
        self.response = response
    }

    var payload: AuthorityWire.Value {
        .object([
            AuthorityWire.ResponseKey.query: .string(query),
            AuthorityWire.ResponseKey.results: .array(response.results.map(\.payload)),
            AuthorityWire.ResponseKey.truncated: .bool(response.truncated)
        ])
    }
}

public struct LocateManyResponse: Equatable, Sendable {

    public let groups: [LocateManyGroup]

    public let limitApplied: Int
    public let warnings: [String]

    public init(groups: [LocateManyGroup],
                application: LimitApplication,
                warnings: [String]) {
        self.groups = groups
        self.limitApplied = application.applied
        self.warnings = warnings
    }

    public func payload() -> AuthorityWire.Value {
        .object([
            AuthorityWire.ResponseKey.queries: .array(groups.map(\.payload)),
            AuthorityWire.ResponseKey.limitApplied: .int(limitApplied),
            AuthorityWire.ResponseKey.warnings: .array(warnings.map { .string($0) })
        ])
    }

    public func json() throws -> String {
        try AuthorityWire.jsonString(payload())
    }
}
