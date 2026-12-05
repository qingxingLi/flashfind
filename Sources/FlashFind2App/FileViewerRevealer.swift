import AppKit
import FlashFindCore

@MainActor
enum FileViewerRevealer {
    typealias Completion = @MainActor (Bool) -> Void

    static func reveal(_ fileURL: URL, completion: @escaping Completion = { _ in }) {
        let folder = fileURL.deletingLastPathComponent()
        let preferred = UserDefaults.standard.string(forKey: preferredViewerKey)
        let handler = folderHandler(for: folder)
        switch FileViewerRouting.route(for: fileURL,
                                       preferredViewer: preferred,
                                       folderHandler: handler) {
        case .finderReveal(let url):
            NSWorkspace.shared.activateFileViewerSelecting([url])
            completion(true)

        case .openParentFolder(let folder, let bundleID):
            openInPreferredViewer(folder, bundleID: bundleID, completion: completion)
        }
    }

    static func open(_ url: URL, itemKind: String, completion: @escaping Completion) {
        let preferred = UserDefaults.standard.string(forKey: preferredViewerKey)
        let handler = folderHandler(for: url.deletingLastPathComponent())
        switch FileViewerRouting.openingRoute(for: url, itemKind: itemKind,
                                              preferredViewer: preferred,
                                              folderHandler: handler) {
        case .systemDefault(let url):
            completion(NSWorkspace.shared.open(url))

        case .preferredViewer(let url, let bundleID):
            openInPreferredViewer(url, bundleID: bundleID, completion: completion)
        }
    }

    private static func openInPreferredViewer(_ url: URL, bundleID: String,
                                              completion: @escaping Completion) {
        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            completion(NSWorkspace.shared.open(url))
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.open([url], withApplicationAt: appURL,
                                configuration: configuration) { app, error in
            let succeeded = app != nil && error == nil
            Task { @MainActor in completion(succeeded) }
        }
    }

    private static let preferredViewerKey = "NSFileViewer"

    private static func folderHandler(for folder: URL) -> String? {
        let directory = URL(fileURLWithPath: folder.path, isDirectory: true)
        return NSWorkspace.shared.urlForApplication(toOpen: directory)
            .flatMap { Bundle(url: $0)?.bundleIdentifier }
    }
}
