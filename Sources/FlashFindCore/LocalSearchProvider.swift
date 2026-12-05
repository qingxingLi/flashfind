import Foundation

@MainActor public final class LocalSearchProvider: SearchProvider {
    public let source = SearchSource.local
    private var active: UUID?
    private var spotlight: SpotlightProvider?
    private var spotlightTask: Task<[SearchResult], Error>?
    private var folderTask: Task<LocalFolderSearchReport, Error>?
    private var activeEmit: (@MainActor (ProviderEvent) -> Void)?
    private var activeEmitQueryID: UUID?
    public var folders: [URL] = []
    public var includeContent = false
    public var mode: LocalSearchMode = .spotlight
    public init() {}

    public func cancel(queryID: UUID) {
        guard active == queryID else { return }
        let emit = activeEmitQueryID == queryID ? activeEmit : nil
        active = nil
        activeEmit = nil
        activeEmitQueryID = nil
        spotlight?.cancel()
        spotlightTask?.cancel()
        folderTask?.cancel()
        emit?(ProviderEvent(queryID: queryID, sourceID: source.id, state: .cancelled))
    }

    public func search(_ text: String, queryID: UUID, emit: @escaping @MainActor (ProviderEvent)->Void) async {
        folderTask?.cancel()
        spotlight?.cancel()
        spotlightTask?.cancel()
        active = queryID
        activeEmit = emit
        activeEmitQueryID = queryID
        defer {
            if activeEmitQueryID == queryID { activeEmit = nil; activeEmitQueryID = nil }
            if active == queryID { active = nil }
        }
        emit(ProviderEvent(queryID: queryID, sourceID: source.id, state: .searching))
        let parsed = SearchQueryParser.parse(text)
        switch mode {
        case .selectedFolders:
            await searchSelectedFolders(parsed, queryID: queryID, emit: emit)
        case .spotlight:
            await searchWithSpotlight(parsed, queryID: queryID, emit: emit)
        }
    }

    private func searchSelectedFolders(_ parsed: ParsedSearchQuery, queryID: UUID,
                                       emit: @escaping @MainActor (ProviderEvent)->Void) async {
        let folders = self.folders, keywords = parsed.keywords, extensions = parsed.extensions
        do {
            let task = Task.detached(priority: .userInitiated) {
                try LocalFolderSearch.search(keywords, folders: folders, extensions: extensions)
            }
            folderTask = task
            let report = try await task.value
            folderTask = nil
            guard active == queryID, !Task.isCancelled else { return }
            emit(ProviderEvent(queryID: queryID, sourceID: source.id, results: report.results,
                               state: .completed, message: report.warnings.first,
                               resultsIncomplete: !report.warnings.isEmpty))
        } catch is CancellationError {
            folderTask = nil
            guard active == queryID else { return }
            emit(ProviderEvent(queryID: queryID, sourceID: source.id, state: .cancelled))
        } catch let error as FlashFindError {
            folderTask = nil
            guard active == queryID else { return }
            emit(ProviderEvent(queryID: queryID, sourceID: source.id, state: .failed,
                               message: error.errorDescription))
        } catch {
            folderTask = nil
            guard active == queryID else { return }
            emit(ProviderEvent(queryID: queryID, sourceID: source.id, state: .failed,
                               message: "本机搜索暂不可用"))
        }
    }

    private func searchWithSpotlight(_ parsed: ParsedSearchQuery, queryID: UUID,
                                     emit: @escaping @MainActor (ProviderEvent)->Void) async {
        let provider = SpotlightProvider(); spotlight = provider
        do {
            let task = Task<[SearchResult], Error> {
                try await provider.search(parsed.keywords, extensions: parsed.extensions,
                                          includeContent: includeContent)
            }
            spotlightTask = task
            let results = try await task.value
            spotlightTask = nil
            guard active == queryID, !Task.isCancelled else { return }
            emit(ProviderEvent(queryID: queryID, sourceID: source.id, results: results,
                               state: provider.deadlineExceeded ? .timedOut : .completed,
                               message: provider.searchWasIncomplete ? "本机查询达到时间或数量上限" : nil,
                               resultsIncomplete: provider.searchWasIncomplete))
        } catch is CancellationError {
            spotlightTask = nil
            guard active == queryID else { return }
            emit(ProviderEvent(queryID: queryID, sourceID: source.id, state: .cancelled))
        } catch let error as FlashFindError {
            spotlightTask = nil
            guard active == queryID else { return }
            emit(ProviderEvent(queryID: queryID, sourceID: source.id,
                               state: .failed, message: error.errorDescription))
        } catch {
            spotlightTask = nil
            guard active == queryID else { return }
            emit(ProviderEvent(queryID: queryID, sourceID: source.id,
                               state: .failed, message: "本机搜索暂不可用"))
        }
    }
}
