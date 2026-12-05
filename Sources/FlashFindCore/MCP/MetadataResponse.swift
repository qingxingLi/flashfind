import Foundation

public struct MetadataResponse: Equatable, Sendable {

    public let fileID: FileID
    public let sourceID: String
    public let name: String
    public let kind: FileKind
    public let relativePath: String

    public let sizeBytes: Int64?

    public let modified: Date?

    public init(fileID: FileID,
                sourceID: String,
                metadata: PathMetadata,
                relativePath: String) {
        self.fileID = fileID
        self.sourceID = sourceID
        self.name = metadata.name
        self.kind = metadata.kind
        self.relativePath = relativePath
        self.sizeBytes = metadata.sizeBytes
        self.modified = metadata.modified
    }

    public func payload() -> AuthorityWire.Value {
        .object([
            AuthorityWire.ResponseKey.fileID: .string(fileID.value),
            AuthorityWire.ResponseKey.sourceID: .string(sourceID),
            AuthorityWire.ResponseKey.name: .string(name),
            AuthorityWire.ResponseKey.kind: .string(kind.rawValue),
            AuthorityWire.ResponseKey.relativePath: .string(relativePath),
            AuthorityWire.ResponseKey.sizeBytes: sizePayload,
            AuthorityWire.ResponseKey.modified: modifiedPayload
        ])
    }

    private var sizePayload: AuthorityWire.Value {
        guard let sizeBytes else { return .null }
        return .int(Int(sizeBytes))
    }

    private var modifiedPayload: AuthorityWire.Value {
        guard let modified else { return .null }
        return .string(Self.utcFormatter.string(from: modified))
    }

    public static let utcFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }()

    public func json() throws -> String {
        try AuthorityWire.jsonString(payload())
    }
}
