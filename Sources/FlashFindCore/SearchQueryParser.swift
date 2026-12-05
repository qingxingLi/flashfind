import Foundation

public struct ParsedSearchQuery: Equatable {

    public let raw: String

    public let terms: [String]

    public let extensions: [String]

    public var keywords: String { terms.joined(separator: " ") }
    public var hasFormatFilter: Bool { !extensions.isEmpty }

    public var isEmpty: Bool { terms.isEmpty && extensions.isEmpty }

    public init(raw: String, terms: [String], extensions: [String]) {
        self.raw = raw
        self.terms = terms
        self.extensions = extensions
    }

    public static func plain(_ text: String) -> ParsedSearchQuery {
        let terms = text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        return ParsedSearchQuery(raw: text, terms: terms, extensions: [])
    }

    public static func extensionOf(_ name: String) -> String {
        guard let dot = name.lastIndex(of: "."), dot > name.startIndex else { return "" }
        let ext = name[name.index(after: dot)...]
        guard !ext.isEmpty else { return "" }
        return ext.lowercased()
    }

    public func matches(_ name: String) -> Bool {
        guard hasFormatFilter else { return true }
        return extensions.contains(Self.extensionOf(name))
    }
}

public enum FileFormatVocabulary {

    public static let families: [String: [String]] = [
        "ppt": ["ppt", "pptx"],
        "pps": ["pps", "ppsx"],
        "doc": ["doc", "docx"],
        "xls": ["xls", "xlsx"],
        "jpg": ["jpg", "jpeg"],
        "tif": ["tif", "tiff"],
        "heic": ["heic", "heif"],
        "mpg": ["mpg", "mpeg"],
        "yml": ["yml", "yaml"],
        "htm": ["htm", "html"],
    ]

    public static let singles: Set<String> = [
        "pdf", "txt", "md", "rtf", "pages", "numbers", "key", "csv", "wps", "odt",
        "pptx", "ppsx", "docx", "xlsx", "jpeg", "tiff", "heif", "mpeg", "yaml", "html",
        "png", "gif", "bmp", "webp", "svg", "psd", "ai", "eps", "ico",
        "mp4", "mov", "avi", "mkv", "flv", "wmv", "rmvb", "m4v", "ts",
        "mp3", "wav", "flac", "aac", "m4a", "ogg", "wma",
        "zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz", "iso", "dmg", "pkg",
        "dwg", "dxf", "step", "igs", "stl",
        "epub", "mobi", "xmind", "vsdx",
        "json", "xml", "sql", "log", "ini", "cfg",
        "py", "js", "ts", "go", "rs", "java", "sh", "css", "swift",
    ]

    public static let categories: [String: [String]] = [

        "文档": ["doc", "docx", "pdf", "txt", "md", "rtf", "pages", "wps", "odt", "epub"],
        "documents": ["doc", "docx", "pdf", "txt", "md", "rtf", "pages", "wps", "odt", "epub"],
        "document": ["doc", "docx", "pdf", "txt", "md", "rtf", "pages", "wps", "odt", "epub"],

        "表格": ["xls", "xlsx", "csv", "numbers", "ods"],
        "sheet": ["xls", "xlsx", "csv", "numbers", "ods"],
        "excel": ["xls", "xlsx", "csv", "numbers", "ods"],

        "演示": ["ppt", "pptx", "pps", "ppsx", "key"],
        "ppt文档": ["ppt", "pptx", "pps", "ppsx", "key"],
        "slide": ["ppt", "pptx", "pps", "ppsx", "key"],

        "图片": ["jpg", "jpeg", "png", "gif", "bmp", "webp", "heic", "heif", "tif", "tiff", "svg", "psd"],
        "照片": ["jpg", "jpeg", "png", "gif", "bmp", "webp", "heic", "heif", "tif", "tiff"],
        "image": ["jpg", "jpeg", "png", "gif", "bmp", "webp", "heic", "heif", "tif", "tiff", "svg", "psd"],

        "视频": ["mp4", "mov", "avi", "mkv", "flv", "wmv", "rmvb", "m4v", "mpg", "mpeg"],
        "video": ["mp4", "mov", "avi", "mkv", "flv", "wmv", "rmvb", "m4v", "mpg", "mpeg"],

        "音频": ["mp3", "wav", "flac", "aac", "m4a", "ogg", "wma"],
        "音乐": ["mp3", "wav", "flac", "aac", "m4a", "ogg", "wma"],
        "audio": ["mp3", "wav", "flac", "aac", "m4a", "ogg", "wma"],

        "压缩包": ["zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz"],
        "压缩": ["zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz"],
        "archive": ["zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz"],
    ]

    public static let ambiguousBareWords: Set<String> = ["pps"]

    public static var knownExtensions: Set<String> {
        var out = singles
        for (key, values) in families { out.insert(key); out.formUnion(values) }
        for values in categories.values { out.formUnion(values) }
        return out
    }

    public static func extensions(for word: String) -> [String]? {
        let key = word.lowercased()
        if let category = categories[key] { return category }
        if let family = families[key] { return family }
        if knownExtensions.contains(key) { return [key] }
        return nil
    }
}

public enum SearchQueryParser {

    public static let explicitPrefixes = ["ext:", "格式:", "type:"]

    public static func parse(_ raw: String) -> ParsedSearchQuery {
        var terms: [String] = []
        var extensions: [String] = []

        let tokens = raw.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        for token in tokens {
            if let explicit = explicitWord(token) {

                append(FileFormatVocabulary.extensions(for: explicit) ?? [explicit], to: &extensions)
                continue
            }
            let lower = token.lowercased()

            if FileFormatVocabulary.ambiguousBareWords.contains(lower) {
                terms.append(token)
                continue
            }
            if let hit = FileFormatVocabulary.extensions(for: lower) {
                append(hit, to: &extensions)
                continue
            }
            if let pair = splitDotted(token), !pair.ext.isEmpty {
                if !pair.keyword.isEmpty { terms.append(pair.keyword) }

                append(FileFormatVocabulary.extensions(for: pair.ext) ?? [pair.ext], to: &extensions)
                continue
            }
            terms.append(token)
        }

        return ParsedSearchQuery(raw: raw, terms: terms, extensions: extensions)
    }

    private static func explicitWord(_ token: String) -> String? {
        let lower = token.lowercased()
        for prefix in explicitPrefixes where lower.hasPrefix(prefix) {
            let value = String(token.dropFirst(prefix.count))
            return value.isEmpty ? nil : value
        }
        return nil
    }

    private static func splitDotted(_ token: String) -> (keyword: String, ext: String)? {
        guard let dot = token.lastIndex(of: "."), dot > token.startIndex else { return nil }
        let ext = String(token[token.index(after: dot)...])

        guard !ext.isEmpty, ext.count <= 12,
              ext.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }),
              let first = ext.first, !first.isNumber else { return nil }
        let key = String(token[..<dot])
        return (key == "*" ? "" : key, ext)
    }

    private static func append(_ values: [String], to extensions: inout [String]) {
        for value in values {
            let lowered = value.lowercased()
            if !extensions.contains(lowered) { extensions.append(lowered) }
        }
    }
}
