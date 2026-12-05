import Foundation

@MainActor
public final class MetadataExecutor {

    private let store: FileReferenceStore

    public init(store: FileReferenceStore) {
        self.store = store
    }

    public struct Run: Sendable {
        public let outcome: ToolOutcome

        public let reference: FileReference?

        public var reached: Stage

        public enum Stage: String, Sendable {

            case unknownReference

            case outsideScope

            case noHandle

            case lookedUp
        }
    }

    public func run(fileID: FileID,
                    snapshot: AuthorizedSourceSnapshot,
                    history: HistorySink? = nil,
                    now: Date = Date()) async -> Run {

        let reference: FileReference
        do {
            guard let found = try store.lookup(fileID) else {
                return Run(outcome: Self.failure(.fileNotFound), reference: nil, reached: .unknownReference)
            }
            reference = found
        } catch {

            return Run(outcome: Self.failure(.internalError), reference: nil, reached: .unknownReference)
        }

        guard snapshot.contains(reference.sourceID) else {
            return Run(outcome: Self.failure(.sourceDenied), reference: reference, reached: .outsideScope)
        }

        guard let handle = snapshot.execution(for: reference.sourceID) else {
            return Run(outcome: Self.failure(.sourceUnavailable), reference: reference, reached: .noHandle)
        }

        let outcome = await handle.metadata(canonicalRelativePath: reference.canonicalRelativePath)
        switch outcome {
        case .found(let metadata):
            let response = MetadataResponse(fileID: fileID,
                                            sourceID: reference.sourceID,
                                            metadata: metadata,
                                            relativePath: reference.canonicalRelativePath)
            guard let json = try? response.json() else {
                return Run(outcome: Self.failure(.internalError), reference: reference, reached: .lookedUp)
            }

            if let history {
                history.metadata(AccessEvent(sessionID: history.context.sessionID,
                                             agentID: history.context.agentID,
                                             fileID: fileID,
                                             sourceID: reference.sourceID,
                                             action: .metadata,
                                             timestamp: now,
                                             lastKnownRelativePath: reference.canonicalRelativePath))
            }

            return Run(outcome: .success(json: json), reference: reference, reached: .lookedUp)

        case .notFound:

            return Run(outcome: Self.failure(.fileNotFound), reference: reference, reached: .lookedUp)

        case .unavailable:
            return Run(outcome: Self.failure(.sourceUnavailable), reference: reference, reached: .lookedUp)

        case .needsAuth:
            return Run(outcome: Self.failure(.authRequired), reference: reference, reached: .lookedUp)

        case .unsupported:

            return Run(outcome: Self.failure(.internalError), reference: reference, reached: .lookedUp)
        }
    }

    public enum FailureCode: String, Equatable, Sendable, CaseIterable {
        case fileNotFound = "file_not_found"
        case sourceDenied = "source_denied"
        case sourceUnavailable = "source_unavailable"
        case authRequired = "auth_required"
        case internalError = "internal_error"

        public var message: String {
            switch self {
            case .fileNotFound:
                return "That file is no longer at the path FlashFind recorded for it. "
                     + "It may have been moved, renamed, or deleted. "
                     + "Search again to get a current file_id."
            case .sourceDenied:
                return "This file belongs to a source that is not available for AI access right now. "
                     + "Ask the user to enable it in FlashFind settings."
            case .sourceUnavailable:
                return "That source is not reachable right now. "
                     + "Ask the user to check it, then try again."
            case .authRequired:
                return "A source needs to be signed in again in FlashFind before it can be read. "
                     + "Ask the user to reconnect it, then try again."
            case .internalError:
                return "FlashFind could not read the metadata for this file."
            }
        }
    }

    static func failure(_ code: FailureCode) -> ToolOutcome {
        .failure(code: code.rawValue, message: code.message)
    }
}
