import Foundation

public struct PathMetadata: Equatable, Sendable {

    public let name: String
    public let kind: FileKind

    public let sizeBytes: Int64?

    public let modified: Date?

    public init(name: String, kind: FileKind, sizeBytes: Int64?, modified: Date?) {
        self.name = name
        self.kind = kind
        self.sizeBytes = sizeBytes
        self.modified = modified
    }
}

public enum MetadataOutcome: Equatable, Sendable {

    case found(PathMetadata)

    case notFound

    case unavailable

    case needsAuth

    case unsupported
}

@MainActor
public protocol PathMetadataProviding: AnyObject {

    func metadata(canonicalRelativePath: String) async -> MetadataOutcome
}
