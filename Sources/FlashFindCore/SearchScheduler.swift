import Foundation

public enum SearchOwner: Hashable, Sendable {
    case ui
    case mcp(sessionID: String)

    public var isUserInteractive: Bool { self == .ui }

    public var label: String {
        switch self {
        case .ui: return "ui"
        case .mcp(let sid): return "mcp:\(sid)"
        }
    }
}

@MainActor
public final class SearchScheduler {
    public var queueWaitMs: Int = 10_000

    private struct Entry {
        let queryID: UUID
        let text: String
        let owner: SearchOwner
        let sourceID: String
        let provider: any SearchProvider
        let emit: @MainActor (ProviderEvent) -> Void
        let deadline: Date
        let rootLimit: SearchRootLimit?
    }

    private let providers: [any SearchProvider]
    private let now: () -> Date

    private var running: [String: Entry] = [:]

    private var cancelling: [String: Entry] = [:]

    private var queues: [String: [Entry]] = [:]

    public private(set) var rejectedCancelCount: Int = 0

    public private(set) var lastRejectedCancel: (requester: SearchOwner,
                                                 targetOwner: SearchOwner,
                                                 queryID: UUID,
                                                 sourceID: String)?

    public init(providers: [any SearchProvider], now: @escaping () -> Date = Date.init) {
        self.providers = providers
        self.now = now
    }

    public func submit(text: String,
                       queryID: UUID,
                       owner: SearchOwner,
                       provider: any SearchProvider,
                       supersedePrevious: Bool,
                       rootLimit: SearchRootLimit? = nil,
                       emit: @escaping @MainActor (ProviderEvent) -> Void) {
        reapExpired()
        if supersedePrevious {
            supersedeAll(owner: owner, keeping: queryID)
        }
        enqueue(text: text, queryID: queryID, owner: owner, provider: provider, rootLimit: rootLimit, emit: emit)
    }

    public func submit(text: String,
                       queryID: UUID,
                       owner: SearchOwner,
                       sources: Set<String>? = nil,
                       supersedePrevious: Bool? = nil,
                       rootLimit: SearchRootLimit? = nil,
                       emit: @escaping @MainActor (ProviderEvent) -> Void) {
        reapExpired()
        let supersede = supersedePrevious ?? owner.isUserInteractive
        if supersede {
            supersedeAll(owner: owner, keeping: queryID)
        }
        for provider in providers where sources == nil || sources!.contains(provider.source.id) {
            enqueue(text: text, queryID: queryID, owner: owner, provider: provider, rootLimit: rootLimit, emit: emit)
        }
    }

    private func enqueue(text: String,
                         queryID: UUID,
                         owner: SearchOwner,
                         provider: any SearchProvider,
                         rootLimit: SearchRootLimit?,
                         emit: @escaping @MainActor (ProviderEvent) -> Void) {
        let sid = provider.source.id
        let entry = Entry(queryID: queryID,
                          text: text,
                          owner: owner,
                          sourceID: sid,
                          provider: provider,
                          emit: emit,
                          deadline: now().addingTimeInterval(Double(queueWaitMs) / 1000),
                          rootLimit: rootLimit)

        if running[sid] == nil, cancelling[sid] == nil, queues[sid] == nil {
            start(entry)
            return
        }
        if owner.isUserInteractive {
            queues[sid, default: []].insert(entry, at: 0)
        } else {
            queues[sid, default: []].append(entry)
        }
    }

    private func start(_ entry: Entry) {
        running[entry.sourceID] = entry
        Task { @MainActor [weak self] in
            await entry.provider.search(entry.text, queryID: entry.queryID, owner: entry.owner,
                                        rootLimit: entry.rootLimit) { event in
                entry.emit(event)
            }
            self?.finished(sourceID: entry.sourceID, queryID: entry.queryID)
        }
    }

    private func finished(sourceID: String, queryID: UUID) {
        if running[sourceID]?.queryID == queryID {
            running[sourceID] = nil
        } else if cancelling[sourceID]?.queryID == queryID {
            cancelling[sourceID] = nil
        } else {
            return
        }
        drain(sourceID)
    }

    private func drain(_ sourceID: String) {
        guard running[sourceID] == nil, cancelling[sourceID] == nil else { return }
        guard var queued = queues[sourceID], !queued.isEmpty else {
            queues[sourceID] = nil
            return
        }
        let next = queued.removeFirst()
        queues[sourceID] = queued.isEmpty ? nil : queued
        start(next)
    }

    private func supersedeAll(owner: SearchOwner, keeping queryID: UUID) {
        for sid in Array(queues.keys) {
            guard let queued = queues[sid] else { continue }
            var kept: [Entry] = []
            for entry in queued {
                guard entry.owner == owner, entry.queryID != queryID else {
                    kept.append(entry); continue
                }
                emitTerminal(entry, state: .cancelled)
            }
            queues[sid] = kept.isEmpty ? nil : kept
        }

        for sid in Array(running.keys) {
            guard let entry = running[sid],
                  entry.owner == owner,
                  entry.queryID != queryID else { continue }
            running[sid] = nil
            cancelling[sid] = entry
            entry.provider.cancel(queryID: entry.queryID)
        }
    }

    public func cancel(queryID: UUID, requester: SearchOwner) {
        for sid in Array(queues.keys) {
            guard let queued = queues[sid] else { continue }
            var kept: [Entry] = []
            for entry in queued {
                guard entry.queryID == queryID else { kept.append(entry); continue }
                guard entry.owner == requester else {
                    reject(requester: requester, target: entry)
                    kept.append(entry)
                    continue
                }
                emitTerminal(entry, state: .cancelled)
            }
            queues[sid] = kept.isEmpty ? nil : kept
        }

        for sid in Array(running.keys) {
            guard let entry = running[sid], entry.queryID == queryID else { continue }
            guard entry.owner == requester else {
                reject(requester: requester, target: entry)
                continue
            }
            running[sid] = nil
            cancelling[sid] = entry
            entry.provider.cancel(queryID: queryID)
        }

        for sid in Array(cancelling.keys) {
            guard let entry = cancelling[sid], entry.queryID == queryID else { continue }
            if entry.owner != requester { reject(requester: requester, target: entry) }
        }
    }

    public func cancelAll(owner: SearchOwner) {
        for sid in Array(queues.keys) {
            guard let queued = queues[sid] else { continue }
            var kept: [Entry] = []
            for entry in queued {
                guard entry.owner == owner else { kept.append(entry); continue }
                emitTerminal(entry, state: .cancelled)
            }
            queues[sid] = kept.isEmpty ? nil : kept
        }

        for sid in Array(running.keys) {
            guard let entry = running[sid], entry.owner == owner else { continue }
            running[sid] = nil
            cancelling[sid] = entry
            entry.provider.cancel(queryID: entry.queryID)
        }

    }

    private func reject(requester: SearchOwner, target: Entry) {
        rejectedCancelCount += 1
        lastRejectedCancel = (requester, target.owner, target.queryID, target.sourceID)
    }

    @discardableResult
    private func emitTerminal(_ entry: Entry,
                              state: ProviderSearchState,
                              message: String? = nil) -> ProviderEvent {
        let event = ProviderEvent(queryID: entry.queryID,
                                  sourceID: entry.sourceID,
                                  state: state,
                                  message: message)
        entry.emit(event)
        return event
    }

    @discardableResult
    public func reapExpired() -> [ProviderEvent] {
        let t = now()
        var expired: [ProviderEvent] = []
        for sid in Array(queues.keys) {
            guard let queued = queues[sid] else { continue }
            var kept: [Entry] = []
            for entry in queued {
                guard entry.deadline <= t else { kept.append(entry); continue }
                expired.append(emitTerminal(entry,
                                            state: .timedOut,
                                            message: "排队等待超过上限，本次搜索没有执行"))
            }
            queues[sid] = kept.isEmpty ? nil : kept
        }
        return expired
    }

    public func runningQuery(sourceID: String) -> UUID? { running[sourceID]?.queryID }

    public func cancellingQuery(sourceID: String) -> UUID? { cancelling[sourceID]?.queryID }

    public func queuedCount(sourceID: String) -> Int { queues[sourceID]?.count ?? 0 }

    public var queuedTotal: Int { queues.values.reduce(0) { $0 + $1.count } }

    public var runningSources: Set<String> { Set(running.keys) }

    public var cancellingSources: Set<String> { Set(cancelling.keys) }

    public func queuedOwners(sourceID: String) -> [SearchOwner] {
        (queues[sourceID] ?? []).map(\.owner)
    }
}
