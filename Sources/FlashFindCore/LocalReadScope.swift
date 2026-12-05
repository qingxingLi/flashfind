import Foundation

public enum LocalReadScope {

    public static func allows(absolutePath: String,
                              mode: LocalSearchMode,
                              folders: [URL]) -> Bool {
        guard mode == .selectedFolders else { return true }

        guard !folders.isEmpty else { return false }

        let target = canonical(absolutePath)
        return folders.contains { folder in
            let root = canonical(folder.path)
            if target == root { return true }
            return target.hasPrefix(root.hasSuffix("/") ? root : root + "/")
        }
    }

    private static func canonical(_ path: String) -> String {
        URL(fileURLWithPath: path)
            .standardizedFileURL
            .resolvingSymlinksInPath()
            .path
    }
}
