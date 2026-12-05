import Foundation

public enum FileViewerRoute: Equatable, Sendable {

    case finderReveal(URL)

    case openParentFolder(URL, appBundleIdentifier: String)
}

public enum FileViewerOpenRoute: Equatable, Sendable {

    case systemDefault(URL)

    case preferredViewer(URL, appBundleIdentifier: String)
}

public enum FileViewerRouting {

    public static let finderBundleIdentifier = "com.apple.finder"

    public static let directoryKind = "directory"

    public static func preferredViewerBundleIdentifier(preferredViewer: String?,
                                                       folderHandler: String?) -> String? {
        let chosen = normalized(preferredViewer) ?? normalized(folderHandler)
        guard let chosen, chosen != finderBundleIdentifier else { return nil }
        return chosen
    }

    public static func route(for fileURL: URL,
                             preferredViewer: String?,
                             folderHandler: String?) -> FileViewerRoute {
        guard let viewer = preferredViewerBundleIdentifier(preferredViewer: preferredViewer,
                                                           folderHandler: folderHandler) else {
            return .finderReveal(fileURL)
        }
        return .openParentFolder(fileURL.deletingLastPathComponent(),
                                 appBundleIdentifier: viewer)
    }

    public static func openingRoute(for url: URL,
                                    itemKind: String?,
                                    preferredViewer: String?,
                                    folderHandler: String?) -> FileViewerOpenRoute {
        guard let viewer = preferredViewerBundleIdentifier(preferredViewer: preferredViewer,
                                                           folderHandler: folderHandler),
              isDirectory(itemKind: itemKind, url: url) else {
            return .systemDefault(url)
        }
        return .preferredViewer(url, appBundleIdentifier: viewer)
    }

    private static func isDirectory(itemKind: String?, url: URL) -> Bool {
        if let itemKind = normalized(itemKind) {
            return itemKind == directoryKind
        }
        return url.hasDirectoryPath
    }

    private static func normalized(_ identifier: String?) -> String? {
        guard let trimmed = identifier?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else { return nil }
        return trimmed
    }
}
