import AppKit
import SwiftUI
import FlashFindCore

struct SearchKeyboardScope: NSViewRepresentable {
    let enabled: Bool
    let accepts: (NSWindow) -> Bool
    let searchFocused: Bool
    let query: String
    let hasSelectableResult: Bool
    let resultsActive: Bool
    let move: (Int) -> Void
    let submit: () -> Void
    let reveal: () -> Void
    let quickLook: () -> Void
    let copyPath: () -> Void
    let hide: () -> Void
    let hasSearchToken: Bool
    let keywordEmpty: Bool
    let deleteSearchToken: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.install(on: view)
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {
        let c = context.coordinator
        c.enabled = enabled
        c.accepts = accepts
        if c.query != query || !hasSelectableResult { c.navigation.reset() }
        c.query = query
        c.hasSelectableResult = hasSelectableResult
        c.searchFocused = searchFocused
        c.resultsActive = resultsActive
        c.move = move; c.submit = submit; c.reveal = reveal
        c.quickLook = quickLook; c.copyPath = copyPath; c.hide = hide
        c.hasSearchToken = hasSearchToken; c.keywordEmpty = keywordEmpty
        c.deleteSearchToken = deleteSearchToken
    }
    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) { coordinator.uninstall() }

    final class Coordinator {
        var enabled = false
        var accepts: ((NSWindow) -> Bool)?
        var searchFocused = false
        var query = ""
        var hasSelectableResult = false
        var resultsActive = false
        var navigation = SearchResultNavigation()
        var move: ((Int) -> Void)?
        var submit: (() -> Void)?
        var reveal: (() -> Void)?
        var quickLook: (() -> Void)?
        var copyPath: (() -> Void)?
        var hide: (() -> Void)?
        var hasSearchToken = false
        var keywordEmpty = true
        var deleteSearchToken: (() -> Void)?
        weak var view: NSView?
        private var monitor: Any?

        func install(on view: NSView) {
            self.view = view
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { [weak self] event in
                guard let self, self.enabled, let window = event.window,
                      self.accepts?(window) == true else { return event }
                if event.type == .leftMouseDown {
                    self.navigation.reset()
                    return event
                }
                guard window.isKeyWindow, window.attachedSheet == nil else { return event }
                let editor = window.firstResponder as? NSTextView
                var responderView = window.firstResponder as? NSView
                var inResults = false
                while let candidate = responderView {
                    if candidate is NSTableView || candidate is NSCollectionView { inResults = true; break }
                    responderView = candidate.superview
                }
                let navigating = self.navigation.isActive && self.hasSelectableResult
                let flags = event.modifierFlags
                let context = SearchKeyContext(
                    keyCode: event.keyCode,
                    hasCommand: flags.contains(.command),
                    hasOtherModifier: !flags.intersection([.option, .control, .shift]).isEmpty,
                    inSearchField: self.searchFocused && editor != nil && !navigating,
                    inResults: inResults || navigating || self.resultsActive,
                    isComposing: editor?.hasMarkedText() == true,
                    hasSearchToken: self.hasSearchToken,
                    keywordEmpty: self.keywordEmpty && (editor?.string.isEmpty ?? true))
                let route = SearchKeyRouter.route(context)
                self.navigation.record(route, hasResult: self.hasSelectableResult)
                switch route {
                case .move(let delta): self.move?(delta); return nil
                case .submit: self.submit?(); return nil
                case .reveal: self.reveal?(); return nil
                case .quickLook: self.quickLook?(); return nil
                case .copyPath: self.copyPath?(); return nil
                case .hide: self.hide?(); return nil
                case .deleteSearchToken: self.deleteSearchToken?(); return nil
                case .passThrough: return event
                }
            }
        }
        func uninstall() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
        deinit { uninstall() }
    }
}
