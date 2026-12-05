import Foundation

public enum LocalSearchMode: String, CaseIterable, Identifiable, Sendable {
    case spotlight, selectedFolders
    public var id: String { rawValue }
    public var title: String { self == .spotlight ? "系统索引（Spotlight）" : "已选文件夹（无需系统索引）" }
}

public enum LocalScopeChoice: String, CaseIterable, Identifiable, Sendable {
    case wholeMac
    case selectedFolders
    case off

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .wholeMac: return "整台 Mac"
        case .selectedFolders: return "只搜索指定文件夹"
        case .off: return "不搜索这台 Mac"
        }
    }

    public var detail: String? {
        switch self {
        case .wholeMac: return "使用系统的 Spotlight 索引，不用挑文件夹"
        case .selectedFolders: return "只在你挑的文件夹里找，不动系统索引"
        case .off: return nil
        }
    }

    public var enabled: Bool { self != .off }

    public var mode: LocalSearchMode { self == .selectedFolders ? .selectedFolders : .spotlight }

    public static func resolve(localEnabled: Bool, mode: LocalSearchMode) -> LocalScopeChoice {
        guard localEnabled else { return .off }
        return mode == .spotlight ? .wholeMac : .selectedFolders
    }
}
public struct LocalFolderSearchReport: Sendable {
    public let results: [SearchResult]
    public let warnings: [String]
    public let visitedCount: Int
}

public enum LocalFolderSearch {
    public static func search(_ text: String, folders: [URL], extensions: [String] = [], limit: Int = Limits.folderSearchResults,
                              maximumEntries: Int = Limits.folderSearchEntries, timeBudget: TimeInterval = 3) throws -> LocalFolderSearchReport {
        let terms = RelativePath.normalized(text).split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let parsed = ParsedSearchQuery(raw: text, terms: terms, extensions: extensions)
        guard !folders.isEmpty else { throw FlashFindError.message("请选择要搜索的本机文件夹；不会自动扫描全盘") }
        guard !terms.isEmpty || parsed.hasFormatFilter else { return LocalFolderSearchReport(results: [], warnings: [], visitedCount: 0) }
        let manager = FileManager.default
        let deadline = ProcessInfo.processInfo.systemUptime + timeBudget
        var results: [SearchResult] = [], warnings: [String] = [], visited = 0, identities = Set<String>()
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey,
                                      .volumeIsLocalKey, .volumeURLKey, .contentModificationDateKey]
        let keySet = Set(keys)
        let now = Date()
        for chosen in folders {
            try Task.checkCancellation()
            let root = chosen.standardizedFileURL
            guard root.isFileURL, root.path != "/" else { throw FlashFindError.message("不能将文件系统根目录用作降级搜索范围，请选择具体文件夹") }
            let metadata = try root.resourceValues(forKeys: keySet)
            guard metadata.isDirectory == true, metadata.isSymbolicLink != true else { throw FlashFindError.message("请选择真实文件夹，不使用符号链接作为搜索根") }
            guard metadata.volumeIsLocal == true else { throw FlashFindError.message("已选文件夹搜索仅支持本机卷；已挂载NAS请通过NAS设置导入") }
            let canonicalRoot = root.resolvingSymlinksInPath().standardizedFileURL.path
            let lexicalPrefix = root.path + "/", canonicalPrefix = canonicalRoot + "/"
            guard canonicalRoot != "/", canonicalRoot != "/System/Volumes/Data",
                  metadata.volume?.resolvingSymlinksInPath().standardizedFileURL.path != canonicalRoot else { throw FlashFindError.message("不能扫描文件系统或整卷根目录，请选择具体文件夹") }
            let rootName = RelativePath.normalized(root.lastPathComponent)
            let rootEvaluation = SearchMatch.evaluate(name: root.lastPathComponent, path: root.path, query: text)
            if (terms.isEmpty || rootEvaluation.grade != .none), parsed.matches(rootName), identities.insert(root.path).inserted {
                var row = SearchResult(id: "local:" + root.path, name: root.lastPathComponent, relativePath: root.path,
                    sourceID: nil, sourceName: "本机·已选文件夹", kind: "directory", size: 0, localURL: root)
                row.rank = rootEvaluation.grade.legacyRank
                row.score = SearchRanking.score(match: rootEvaluation.value, modified: metadata.contentModificationDate, now: now)
                results.append(row)
                if results.count >= limit {
                    warnings.append("已选文件夹搜索达到结果上限，结果可能不完整")
                    return LocalFolderSearchReport(results: results, warnings: warnings, visitedCount: visited)
                }
            }
            let enumerator = manager.enumerator(at: root, includingPropertiesForKeys: keys,
                options: [.skipsPackageDescendants], errorHandler: { url, _ in
                    if warnings.count < 8 { warnings.append("部分目录无法读取：" + url.lastPathComponent) }
                    return true
                })
            guard let enumerator else { warnings.append("文件夹无法读取：" + root.lastPathComponent); continue }
            while let value = enumerator.nextObject() as? URL {
                try Task.checkCancellation()
                if visited >= maximumEntries || ProcessInfo.processInfo.systemUptime >= deadline || results.count >= limit {
                    warnings.append("已选文件夹搜索达到时间或数量上限，结果可能不完整，请缩小目录范围")
                    return LocalFolderSearchReport(results: results.sorted(by: SearchResultMerge.precedes), warnings: warnings, visitedCount: visited)
                }
                visited += 1
                do {
                    let attributes = try value.resourceValues(forKeys: keySet)
                    if attributes.isSymbolicLink == true { enumerator.skipDescendants(); continue }
                    guard value.standardizedFileURL.path.hasPrefix(lexicalPrefix),
                          value.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(canonicalPrefix) else {
                        enumerator.skipDescendants(); warnings.append("已跳过越界路径"); continue
                    }
                    if attributes.isDirectory == true, attributes.volumeIsLocal != true { enumerator.skipDescendants(); continue }
                    let name = RelativePath.normalized(value.lastPathComponent)
                    let evaluation = SearchMatch.evaluate(name: value.lastPathComponent, path: value.path, query: text)
                    guard (terms.isEmpty || evaluation.grade != .none), parsed.matches(name),
                          identities.insert(value.path).inserted else { continue }
                    var row = SearchResult(id: "local:" + value.path, name: value.lastPathComponent, relativePath: value.path,
                        sourceID: nil, sourceName: "本机·已选文件夹", kind: attributes.isDirectory == true ? "directory" : "file",
                        size: Int64(attributes.fileSize ?? 0), localURL: value,
                        rank: evaluation.grade.legacyRank)
                    row.modifiedDate = attributes.contentModificationDate
                    row.score = SearchRanking.score(match: evaluation.value, modified: attributes.contentModificationDate, now: now)
                    results.append(row)
                } catch {
                    if warnings.count < 8 { warnings.append("部分条目无法读取：" + value.lastPathComponent) }
                }
            }
        }
        return LocalFolderSearchReport(results: results.sorted(by: SearchResultMerge.precedes), warnings: warnings, visitedCount: visited)
    }
}
