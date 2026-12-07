import Foundation

@MainActor public final class SearchCoordinator {
    public private(set) var queryID: UUID?
    private var providers: [any SearchProvider]

    private let scheduler: SearchScheduler

    private var reapTicker: Task<Void, Never>?

    private var localTask: Task<Void,Never>?
    private var remoteTask: Task<Void,Never>?

    public nonisolated static let remoteSearchesWhileTyping = true

    public var localDebounceNanoseconds: UInt64 = 120_000_000
    public var remoteDebounceNanoseconds: UInt64 = 350_000_000

    public init(providers: [any SearchProvider]) {
        self.providers = providers
        self.scheduler = SearchScheduler(providers: providers)
    }

    public var searchScheduler: SearchScheduler { scheduler }

    private func ensureReapTicker() {
        guard reapTicker == nil else { return }
        reapTicker = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self else { return }
                self.scheduler.reapExpired()
            }
        }
    }

    public func cancel() {
        localTask?.cancel(); localTask=nil
        remoteTask?.cancel(); remoteTask=nil

        scheduler.cancelAll(owner: .ui)
        queryID=nil
    }

    @discardableResult
    public func searchDebounced(_ text: String, sources: Set<String>? = nil, emit: @escaping @MainActor (ProviderEvent)->Void) -> UUID? {
        searchDebounced(text, sources: sources, queryID: UUID(), emit: emit)
    }

    @discardableResult
    public func searchDebounced(_ text: String, sources: Set<String>? = nil, queryID external: UUID, emit: @escaping @MainActor (ProviderEvent)->Void) -> UUID? {
        searchDebounced(text, sources: sources, rootLimit: nil, queryID: external, emit: emit)
    }

    @discardableResult

    public func searchDebounced(_ text: String, sources: Set<String>? = nil, rootLimit: SearchRootLimit?, includeRemote: Bool = true, includeLocal: Bool = true, queryID external: UUID, emit: @escaping @MainActor (ProviderEvent)->Void) -> UUID? {
        let id = external
        supersede(with: id)
        let selected = providers.filter { sources == nil || sources!.contains($0.source.id) }
        let local = selected.filter { $0.source.type == .local }
        let remote = selected.filter { $0.source.type != .local }
        queryID = id
        if includeLocal, !local.isEmpty {
            localTask = run(local, text: text, rootLimit: rootLimit,
                            debounce: includeRemote ? 0 : localDebounceNanoseconds,
                            emit: emit, id: id)
        }

        guard includeRemote || Self.remoteSearchesWhileTyping else { return id }
        if !remote.isEmpty {
            remoteTask = run(remoteProviders(sources: sources),
                             text: text, rootLimit: rootLimit,
                             debounce: includeRemote ? 0 : remoteDebounceNanoseconds,
                             emit: emit, id: id)
        }
        return id
    }

    @discardableResult
    public func search(_ text: String, sources: Set<String>? = nil, emit: @escaping @MainActor (ProviderEvent)->Void) -> UUID {
        search(text, sources: sources, queryID: UUID(), emit: emit)
    }

    @discardableResult
    public func search(_ text: String, sources: Set<String>? = nil, queryID external: UUID, emit: @escaping @MainActor (ProviderEvent)->Void) -> UUID {
        search(text, sources: sources, rootLimit: nil, queryID: external, emit: emit)
    }

    @discardableResult
    public func search(_ text: String, sources: Set<String>? = nil, rootLimit: SearchRootLimit?, queryID external: UUID, emit: @escaping @MainActor (ProviderEvent)->Void) -> UUID {
        let id = external
        supersede(with: id)
        queryID = id
        localTask = run(providers.filter { $0.source.type == .local && (sources == nil || sources!.contains($0.source.id)) },
                        text: text, rootLimit: rootLimit, emit: emit, id: id)
        remoteTask = run(providers.filter { $0.source.type != .local && (sources == nil || sources!.contains($0.source.id)) },
                         text: text, rootLimit: rootLimit, emit: emit, id: id)
        return id
    }

    private func remoteProviders(sources: Set<String>?) -> [any SearchProvider] {
        providers.filter { $0.source.type != .local && (sources == nil || sources!.contains($0.source.id)) }
    }

    private func supersede(with id: UUID) {
        localTask?.cancel(); localTask=nil
        remoteTask?.cancel(); remoteTask=nil
    }

    private func run(_ selected: [any SearchProvider], text: String, rootLimit: SearchRootLimit?,
                     debounce: UInt64 = 0, emit: @escaping @MainActor (ProviderEvent)->Void,
                     id: UUID) -> Task<Void,Never> {
        Task { @MainActor [weak self] in
            guard let self, self.queryID == id, !Task.isCancelled else { return }
            if debounce > 0 {
                try? await Task.sleep(nanoseconds: debounce)
                guard self.queryID == id, !Task.isCancelled else { return }
            }
            self.ensureReapTicker()

            self.scheduler.submit(text: text,
                                  queryID: id,
                                  owner: .ui,
                                  sources: Set(selected.map(\.source.id)),
                                  supersedePrevious: true,
                                  rootLimit: rootLimit) { [weak self] event in

                guard let self, self.queryID == id, event.queryID == id else { return }
                emit(event)
            }
        }
    }
}
