import Foundation

@MainActor
public final class SpotlightProvider {
    private let query = NSMetadataQuery()
    private var observer: NSObjectProtocol?
    private var continuation: CheckedContinuation<[SearchResult], Error>?
    private var deadline: Timer?
    public private(set) var searchWasIncomplete = false
    public private(set) var deadlineExceeded = false
    /// 本次查询的词与「是否打开了内容搜索」，供 `finish()` 标内容命中。
    private var activeTerms: [String] = []
    private var marksContentHits = false
    public init() {}

    /// 与名字判定同一套折叠：大小写与变音符号不敏感。
    private func contains(_ term: String, in name: String) -> Bool {
        func fold(_ text: String) -> String {
            text.folding(options: [.caseInsensitive, .diacriticInsensitive],
                         locale: Locale(identifier: "en_US_POSIX"))
        }
        return fold(name).contains(fold(term))
    }
    /// - Parameters:
    ///   - text: 名字关键词（已由 `SearchQueryParser` 剥离格式词）。
    ///   - extensions: 格式限制。**直接写进 Spotlight 谓词**，而不是取回来再筛：
    ///     Spotlight 一次查询只回前 200 条，先取后筛会把真想要的结果挤掉。
    ///     两者都为空时才返回空（没有任何条件可查）。
    ///   - folders: 查询范围。**产品代码一律走默认空值，不要传** ——
    ///     这条路的含义是「整台 Mac」，而残留的旧文件夹会把它缩成那几个目录，
    ///     界面写着全盘却搜不到全盘（审核新发现）。要限定目录请走
    ///     `LocalFolderSearch`（真遍历、不碰索引）。
    public func search(_ text: String, extensions: [String] = [], folders: [URL] = [],
                       includeContent: Bool = false) async throws -> [SearchResult] {
        searchWasIncomplete = false;deadlineExceeded = false
        let terms = text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !terms.isEmpty || !extensions.isEmpty else { return [] }
        // 结果行要标「这行不是文件名命中来的」，判据是这些词有没有出现在文件名里。
        self.activeTerms = terms
        self.marksContentHits = includeContent
        let availability = await SpotlightAvailability.inspect()
        try Task.checkCancellation()
        guard availability.state == .available else { throw FlashFindError.message(availability.message) }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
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
                // 内容搜索比只搜名字慢一个量级（要读索引里的正文），5 秒预算会
                // 经常撞成「结果不完整」；打开它时单独给 10 秒。名字搜索保持 5 秒。
                let budget: TimeInterval = includeContent ? 10 : 5
                deadline = Timer(timeInterval: budget, repeats: false) { [weak self] _ in
                    MainActor.assumeIsolated { self?.deadlineExceeded = true; self?.searchWasIncomplete = true; self?.finish() }
                }
                RunLoop.main.add(deadline!, forMode: .common)
                if !query.start() { complete(.failure(FlashFindError.message("Spotlight 查询未能启动，请检查系统索引"))) }
            }
        } onCancel: { Task { @MainActor [weak self] in self?.cancel() } }
    }
    public func cancel() { complete(.failure(CancellationError())) }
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
            // ★ 「名字里一个词都没有」才标内容命中：名字命中却挂个「内容」角标，
            //   用户会以为这行的文件名不含关键词。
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
