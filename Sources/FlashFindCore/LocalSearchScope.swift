import Foundation

public struct LocalSearchScope: Equatable, Sendable {

    public let folders: [URL]
    public let mode: LocalSearchMode
    public let includeContent: Bool

    public init(folders: [URL], mode: LocalSearchMode, includeContent: Bool) {
        self.folders = folders
        self.mode = mode
        self.includeContent = includeContent
    }

    public static func assemble(folders: [URL], mode: LocalSearchMode,
                                includeContent: Bool) -> LocalSearchScope {
        LocalSearchScope(folders: folders, mode: mode, includeContent: includeContent)
    }

    public var usesFolders: Bool { mode == .selectedFolders }

    public var isDegraded: Bool { mode == .selectedFolders && folders.isEmpty }
}
