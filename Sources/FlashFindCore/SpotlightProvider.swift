import Foundation

@MainActor
public final class SpotlightProvider {
    private let query = NSMetadataQuery()
    private var observer: NSObjectProtocol?
    private var continuation: CheckedContinuation<[SearchResult], Error>?
    private var deadline: Timer?
    public private(set) var searchWasIncomplete = false
    public private(set) var deadlineExceeded = false
    private var activeTerms: [String] = []
    private var marksContentHits = false
    private var cancelled = false
    /// 可注入，便于单测确定性复现 `await mdutil` 期间的取消竞态。
    public var inspectAvailability: @Sendable () async -> SpotlightAvailability = {
        await SpotlightAvailability.inspect()
    }
    public init() {}

    private func contains(_ term: String, in name: String) -> Bool {
        func fold(_ text: String) -> String {
            text.folding(options: [.caseInsensitive, .diacriticInsensitive],
                         locale: Locale(identifier: "en_US_POSIX"))
        }
        return fold(name).contains(fold(term))
    }
    public func search(_ text: String, extensions: [String] = [], folders: [URL] = [],
                       includeContent: Bool = false) async throws -> [SearchResult] {
        searchWasIncomplete = false;deadlineExceeded = false;cancelled = false
        let terms = text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !terms.isEmpty || !extensions.isEmpty else { return [] }
        self.activeTerms = terms
        self.marksContentHits = includeContent
        let availability = await inspectAvailability()
        try Task.checkCancellation()
        guard !cancelled else { throw CancellationError() }
        guard availability.state == .available else { throw FlashFindError.message(availability.message) }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                // 在 await 期间若已被取消，绝不再启动查询、也不占调度槽。
                guard !cancelled, !Task.isCancelled else {
                    continuation.resume(throwing: CancellationError()); return
                }
                self.continuation = continuation
                query.searchScopes = folders.isEmpty ? [NSMetadataQueryLocalComputerScope] : folders
                guard let predicate = SpotlightPredicate.build(terms: terms, extensions: extensions,
                                                              includeContent: includeContent) else {
                    complete(.success([])); return
                }
                query.predicate = predicate
                observer = NotificationCenter.default.addObserver(forName: .NSMetadataQueryDidFinishGathering,
                                                                  object: query, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.finish() }
                }
                let budget: TimeInterval = includeContent ? 10 : 5
                deadline = Timer(timeInterval: budget, repeats: false) { [weak self] _ in
                    MainActor.assumeIsolated { self?.deadlineExceeded = true; self?.searchWasIncomplete = true; self?.finish() }
                }
                RunLoop.main.add(deadline!, forMode: .common)
                if !query.start() { complete(.failure(FlashFindError.message("Spotlight 查询未能启动，请检查系统索引"))) }
            }
        } onCancel: { Task { @MainActor [weak self] in self?.cancel() } }
    }
    public func cancel() { cancelled = true; complete(.failure(CancellationError())) }
    private func finish() {
        guard continuation != nil else { return }
        query.disableUpdates()
        searchWasIncomplete = searchWasIncomplete || query.resultCount > 200
        var results: [SearchResult] = []
        for index in 0..<min(query.resultCount, 200) {
            guard let item = query.result(at: index) as? NSMetadataItem,
                  let path = item.value(forAttribute: NSMetadataItemPathKey) as? String else { continue }
            let url = URL(fileURLWithPath: path)
            guard (try? url.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) == true else { continue }
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey])
            results.append(SearchResult(id: "local:" + path, name: url.lastPathComponent, relativePath: path,
                                        sourceID: "local_mac", sourceName: "本机", kind: values?.isDirectory == true ? "directory" : "file",
                                        size: values?.fileSize.map(Int64.init), localURL: url))
            results[results.count - 1].modifiedDate = values?.contentModificationDate
            if marksContentHits, !activeTerms.isEmpty,
               !activeTerms.allSatisfy({ contains($0, in: url.lastPathComponent) }) {
                results[results.count - 1].matchedContentOnly = true
            }
        }
        complete(.success(results))
    }
    private func complete(_ result: Result<[SearchResult], Error>) {
        guard let continuation else { return }
        self.continuation = nil; query.stop(); deadline?.invalidate(); deadline = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }; observer = nil
        continuation.resume(with: result)
    }
}
