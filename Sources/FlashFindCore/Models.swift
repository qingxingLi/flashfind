import Foundation

public struct NASAuthorizationScope: Hashable, Sendable {

    public let id: String

    public let label: String

    public let required: Bool

    public init(id: String, label: String, required: Bool) {
        self.id = id
        self.label = label
        self.required = required
    }
}

public enum FlashFindError: LocalizedError {
    case message(String)

    case coreFailure(kind: String, reason: String?, apiCode: Int?)

    case authorizationRequired(url: URL, validFor: TimeInterval, rejected: Bool,
                               scopes: [NASAuthorizationScope] = [])
    public var errorDescription: String? {
        switch self {
        case let .message(text): return text
        case let .coreFailure(kind, _, _): return kind
        case let .authorizationRequired(_, _, rejected, _):
            return rejected ? "授权码没有被接受，请重新授权" : "需要到浏览器里完成授权"
        }
    }

    public var coreReason: String? {
        if case let .coreFailure(_, reason, _) = self { return reason }
        return nil
    }
    public var coreApiCode: Int? {
        if case let .coreFailure(_, _, apiCode) = self { return apiCode }
        return nil
    }
}

public struct SearchResult: Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var relativePath: String
    public var sourceID: String?
    public var sourceName: String
    public var kind: String
    public var size: Int64?
    public var localURL: URL?
    public var rank: Int

    public var score: Double = 0
    public var modifiedDate: Date?
    public var sourceType: SearchSourceType = .nas
    public var isOnline = true
    public var openTarget: SearchOpenTarget = .unavailable

    public var hasWebOpenTarget: Bool {
        if case .webURL = openTarget { return true }
        return false
    }
    public var canOpen = false

    public var matchedContentOnly = false
    public var path: String { relativePath }
    public var fileType: String = "file"
    public var connectionID: String?
    public var connectionName: String?
    public var accountProfile: String?
    public var permissionRevision: UInt64
    public var displayPath: String { sourceID == nil ? relativePath : SMBPath.display(relativePath) }
    public init(id: String, name: String, relativePath: String, sourceID: String?, sourceName: String,
                kind: String, size: Int64?, localURL: URL?, rank: Int = 3,
                connectionID: String? = nil, connectionName: String? = nil,
                accountProfile: String? = nil, permissionRevision: UInt64 = 0) {
        self.id = id; self.name = name; self.relativePath = relativePath; self.sourceID = sourceID
        self.sourceName = sourceName; self.kind = kind; self.size = size; self.localURL = localURL; self.rank = rank
        self.fileType = kind == "directory" ? "folder" : (localURL?.pathExtension.isEmpty == false ? localURL!.pathExtension : "file")
        self.sourceType = localURL == nil ? .nas : .local
        if let localURL { self.openTarget = .mountedFile(localURL); self.canOpen = FileManager.default.fileExists(atPath: localURL.path) }
        self.connectionID = connectionID; self.connectionName = connectionName
        self.accountProfile = accountProfile; self.permissionRevision = permissionRevision
    }
}

public enum RelativePath {

    public static func isSafe(_ path: String) -> Bool {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\0") else { return false }
        return !path.split(separator: "/", omittingEmptySubsequences: false)
            .contains(where: { $0.isEmpty || $0 == "." || $0 == ".." })
    }

    public static func validate(_ path: String) throws {
        guard isSafe(path) else {
            throw FlashFindError.message("文件路径不安全，已阻止访问。请回到搜索窗重新选择。")
        }
    }

    public enum CanonicalError: Error, Equatable, Sendable {

        case empty(raw: String)

        case escapesSourceRoot(raw: String)
    }

    public static func canonical(_ raw: String) throws -> String {
        var parts: [Substring] = []
        for segment in raw.replacingOccurrences(of: "\\", with: "/").split(separator: "/") {
            if segment == "." { continue }
            if segment == ".." {
                guard !parts.isEmpty else { throw CanonicalError.escapesSourceRoot(raw: raw) }
                parts.removeLast()
                continue
            }
            parts.append(segment)
        }
        guard !parts.isEmpty else { throw CanonicalError.empty(raw: raw) }
        return (parts.joined(separator: "/") as NSString).precomposedStringWithCanonicalMapping
    }

    public static func relative(_ path: String, under root: String) -> String {
        var rest = String(path.dropFirst(root.count))
        while rest.hasPrefix("/") { rest.removeFirst() }
        return rest
    }

    public static func normalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }
}
