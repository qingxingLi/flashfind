import Foundation

public struct SearchSession: Sendable, Equatable, Identifiable {
    public let queryID: UUID
    public let sourceID: String

    public let attempt: Int
    public let startedAt: Date

    public var remoteTaskID: String?

    public var id: UUID { queryID }

    public init(queryID: UUID, sourceID: String, attempt: Int = 1,
                startedAt: Date = Date(), remoteTaskID: String? = nil) {
        self.queryID = queryID; self.sourceID = sourceID; self.attempt = attempt
        self.startedAt = startedAt; self.remoteTaskID = remoteTaskID
    }

}

public enum SearchSessionState: String, Sendable, CaseIterable {
    case idle, starting, polling, fetching, stopping, cleaning, finished
    case cancelled, failed, orphaned

    public var isTerminal: Bool {
        switch self {
        case .finished, .cancelled, .failed, .orphaned: return true
        case .idle, .starting, .polling, .fetching, .stopping, .cleaning: return false
        }
    }

    public var holdsRemoteTask: Bool {
        switch self {
        case .starting, .polling, .fetching, .stopping: return true
        case .idle, .cleaning, .finished, .cancelled, .failed, .orphaned: return false
        }
    }

    public var allowedNext: Set<SearchSessionState> {
        switch self {
        case .idle:      return [.starting, .cancelled]
        case .starting:  return [.polling, .fetching, .stopping, .cleaning, .finished, .cancelled, .failed, .orphaned]
        case .polling:   return [.polling, .fetching, .stopping, .cleaning, .finished, .cancelled, .failed, .orphaned]
        case .fetching:  return [.polling, .fetching, .stopping, .cleaning, .finished, .cancelled, .failed, .orphaned]
        case .stopping:  return [.cleaning, .finished, .cancelled, .failed, .orphaned]
        case .cleaning:  return [.finished, .cancelled, .failed, .orphaned]
        case .finished, .cancelled, .failed, .orphaned: return []
        }
    }

    public static func terminal(providerState: ProviderSearchState, cleanupState: String?) -> SearchSessionState {
        switch providerState {
        case .cancelled: return .cancelled
        case .failed: return .failed
        case .searching: return .failed
        default: break
        }
        if let cleanupState, (cleanupState == "pending" || cleanupState == "orphaned") { return .orphaned }
        return .finished
    }
}

public struct RejectedTransition: Sendable, Equatable {
    public let from: String
    public let to: String
    public init(from: String, to: String) { self.from = from; self.to = to }
}

public final class SearchSessionMachine {
    public let session: SearchSession
    public private(set) var state: SearchSessionState = .idle
    public private(set) var trail: [String] = []
    public private(set) var rejected: [RejectedTransition] = []

    public init(session: SearchSession) { self.session = session }

    @discardableResult
    public func transition(to next: SearchSessionState) -> Bool {
        guard state.allowedNext.contains(next) else {
            rejected.append(RejectedTransition(from: state.rawValue, to: next.rawValue))
            return false
        }
        state = next
        trail.append(next.rawValue)
        return true
    }

    public var isTerminal: Bool { state.isTerminal }

    @discardableResult
    public func forceTerminal(_ next: SearchSessionState) -> Bool {
        guard next.isTerminal else {
            rejected.append(RejectedTransition(from: state.rawValue, to: next.rawValue))
            return false
        }

        guard !state.isTerminal else { return false }
        state = next
        trail.append(next.rawValue)
        return true
    }

    public var terminalState: String? { state.isTerminal ? state.rawValue : nil }
}
