import AppKit
import SwiftUI
import FlashFindCore

@MainActor
final class SettingsWindow: NSObject, NSWindowDelegate {
    static let shared = SettingsWindow()

    private var window: NSWindow?
    private var hosting: NSHostingController<AnyView>?
    private var isPresented = false
    var presentedWindow: NSWindow? { isPresented ? window : nil }
    private var page: SettingsPane = .search
    private weak var model: AppModel?

    func show(model: AppModel, page requested: SettingsPane) {
        page = requested
        self.model = model
        isPresented = true
        model.hideSearch()
        let content = AnyView(SettingsView(model: model, initialPage: page))
        if let hosting, let window {
            hosting.rootView = content
            window.makeKeyAndOrderFront(nil)
            return
        }
        let controller = NSHostingController(rootView: content)
        hosting = controller
        let panel = NSWindow(contentViewController: controller)
        panel.title = SettingsWindowTitle.text
        panel.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        panel.isOpaque = false
        panel.backgroundColor = .windowBackgroundColor
        panel.appearance = AppEnvironment.previewAppearance
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.setContentSize(NSSize(width: 640, height: 620))
        panel.minSize = NSSize(width: 520, height: 520)
        panel.center()
        window = panel
        panel.makeKeyAndOrderFront(nil)
    }

    func close() {
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        isPresented = false
        window?.orderOut(nil)
        restoreSearchPanelIfNeeded(closing: notification.object as? NSWindow, model: model)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { true }
}

@MainActor
final class NASWizardWindow: NSObject, NSWindowDelegate {
    static let shared = NASWizardWindow()

    private var window: NSWindow?
    private var hosting: NSHostingController<AnyView>?
    private var isPresented = false
    var presentedWindow: NSWindow? { isPresented ? window : nil }
    private weak var model: AppModel?
    private var presentationSeq = 0

    func show(model: AppModel) {
        model.hideSearch()
        self.model = model
        isPresented = true
        presentationSeq += 1
        let content = AnyView(NASSourceWizardView(model: model).id(presentationSeq))
        if let hosting, let window {
            hosting.rootView = content
            window.makeKeyAndOrderFront(nil)
            return
        }
        let controller = NSHostingController(rootView: content)
        hosting = controller
        let panel = NSWindow(contentViewController: controller)
        panel.title = "添加搜索来源"
        panel.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        panel.isOpaque = false
        panel.backgroundColor = .windowBackgroundColor
        panel.appearance = AppEnvironment.previewAppearance
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.setContentSize(NSSize(width: 560, height: 620))
        panel.center()
        window = panel
        panel.makeKeyAndOrderFront(nil)
    }

    func close() { window?.close() }

    func windowWillClose(_ notification: Notification) {
        isPresented = false
        model?.cancelDraft()
        window?.orderOut(nil)
        restoreSearchPanelIfNeeded(closing: notification.object as? NSWindow, model: model)
    }
}
