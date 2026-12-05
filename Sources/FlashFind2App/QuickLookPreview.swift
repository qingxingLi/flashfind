import AppKit
import QuickLook
import QuickLookUI

final class QuickLookPreview: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate, @unchecked Sendable {
    private static let lock = NSLock()
    private static var shared: QuickLookPreview?
    private var urls: [URL] = []
    @MainActor private static let controller = QuickLookPanelController()

    @MainActor
    static func present(_ url: URL) {
        lock.lock()
        let host = shared ?? QuickLookPreview()
        shared = host
        let sameItem = host.urls.first == url
        host.urls = [url]
        lock.unlock()

        guard let panel = QLPreviewPanel.shared() else {
            if !NSWorkspace.shared.open(url) { FileViewerRevealer.reveal(url) }
            return
        }
        if panel.isVisible, sameItem {
            panel.orderOut(nil)
            return
        }
        controller.dataSource = host
        if NSApp.nextResponder !== controller {
            controller.nextResponder = NSApp.nextResponder
            NSApp.nextResponder = controller
        }
        panel.updateController()
        panel.makeKeyAndOrderFront(nil)
        panel.reloadData()
    }

    func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        guard event.type == .keyDown, event.keyCode == 49,
              event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else { return false }
        panel.orderOut(nil)
        return true
    }

    private func snapshot() -> [URL] {
        Self.lock.lock(); defer { Self.lock.unlock() }
        return urls
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { snapshot().count }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> any QLPreviewItem {
        let items = snapshot()
        guard items.indices.contains(index) else { return URL(fileURLWithPath: "/") as NSURL }
        return items[index] as NSURL
    }

    func previewPanelDidClose(_ panel: QLPreviewPanel!) {
        Self.lock.lock(); urls = []; Self.lock.unlock()
    }
}

@MainActor
private final class QuickLookPanelController: NSResponder {
    var dataSource: QuickLookPreview?

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { dataSource != nil }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = dataSource
        panel.delegate = dataSource
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = nil
        panel.delegate = nil
    }

}
