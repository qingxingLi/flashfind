import Foundation

public enum SearchResultFilter {


    public static func matches(fileType: SearchFileTypeCatalog.FileType?,
                               name: String,
                               kind: String) -> Bool {
        guard let fileType else { return true }
        if kind == "directory" { return false }
        guard let extensions = FileFormatVocabulary.extensions(for: fileType.formatWord) else { return true }
        return extensions.contains(ParsedSearchQuery.extensionOf(name))
    }


    public static func matches(location: SearchTarget, result: SearchResult) -> Bool {
        switch location {
        case .unrestricted:
            return true
        case .local:
            return SearchSource.isLocalResultSource(result.sourceID)
        case .sourceRoot(let sourceID, let root):
            let sameSource: Bool
            if SearchSource.isLocalResultSource(sourceID) {
                sameSource = SearchSource.isLocalResultSource(result.sourceID)
            } else {
                guard let raw = result.sourceID else { return false }
                sameSource = NASSourceConfig.protocolIdentifier(for: raw)
                    == NASSourceConfig.protocolIdentifier(for: sourceID)
            }
            guard sameSource else { return false }
            return path(result.relativePath, isUnder: root)
        }
    }

    public static func path(_ path: String, isUnder root: String) -> Bool {
        let rootSegments = root.split(separator: "/", omittingEmptySubsequences: true)
        if rootSegments.isEmpty { return true }
        let pathSegments = path.split(separator: "/", omittingEmptySubsequences: true)
        guard pathSegments.count >= rootSegments.count else { return false }
        return Array(pathSegments.prefix(rootSegments.count)) == rootSegments
    }


    public static func rows(_ rows: [SearchResult],
                            fileType: SearchFileTypeCatalog.FileType?,
                            location: SearchTarget) -> [SearchResult] {
        guard fileType != nil || !isUnrestricted(location) else { return rows }
        return rows.filter {
            matches(fileType: fileType, name: $0.name, kind: $0.kind)
                && matches(location: location, result: $0)
        }
    }

    private static func isUnrestricted(_ location: SearchTarget) -> Bool {
        if case .unrestricted = location { return true }
        return false
    }
}
