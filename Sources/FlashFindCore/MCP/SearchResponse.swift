import Foundation

public struct SearchHit: Equatable, Sendable {

    public enum Error: Swift.Error, Equatable, Sendable {
        case unsafePath
    }

    public let fileID: FileID
    public let name: String
    public let relativePath: String
    public let sourceID: String
    public let kind: FileKind

    public init(fileID: FileID,
                name: String,
                relativePath: String,
                sourceID: String,
                kind: FileKind) throws {
        guard RelativePath.isSafe(relativePath) else { throw Error.unsafePath }
        self.fileID = fileID
        self.name = name
        self.relativePath = relativePath
        self.sourceID = sourceID
        self.kind = kind
    }

    var reference: FileReference {
        FileReference(fileID: fileID, sourceID: sourceID, canonicalRelativePath: relativePath)
    }

    var payload: AuthorityWire.Value {
        .object([
            AuthorityWire.ResponseKey.fileID: .string(fileID.value),
            AuthorityWire.ResponseKey.name: .string(name),
            AuthorityWire.ResponseKey.relativePath: .string(relativePath),
            AuthorityWire.ResponseKey.sourceID: .string(sourceID),
            AuthorityWire.ResponseKey.kind: .string(kind.rawValue)
        ])
    }
}

public struct SearchResponse: Equatable, Sendable {

    public let results: [SearchHit]
    public let truncated: Bool
    public let limitApplied: Int
    public let warnings: [String]

    public init(selecting candidates: [SearchHit],
                application: LimitApplication,
                warnings: [String]) {
        self.results = Array(candidates.prefix(application.applied))
        self.truncated = candidates.count > application.applied
        self.limitApplied = application.applied
        self.warnings = warnings
    }

    public func payload() -> AuthorityWire.Value {
        .object([
            AuthorityWire.ResponseKey.results: .array(results.map(\.payload)),
            AuthorityWire.ResponseKey.truncated: .bool(truncated),
            AuthorityWire.ResponseKey.limitApplied: .int(limitApplied),
            AuthorityWire.ResponseKey.warnings: .array(warnings.map { .string($0) })
        ])
    }

    public func json() throws -> String {
        try AuthorityWire.jsonString(payload())
    }
}
