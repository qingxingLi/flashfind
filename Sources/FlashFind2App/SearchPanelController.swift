import AppKit
import SwiftUI
import QuartzCore
import FlashFindCore

enum SearchPanelAnimation {
    static let duration: TimeInterval = 0.18

    static func apply(_ context: NSAnimationContext) {
        context.duration = duration
        context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
    }
}

private final class SearchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

private final class TransparentHostingView<Content: View>: NSHostingView<Content> {
    override var isOpaque: Bool { false }
}

@MainActor
final class SearchWindowRegistry {
    static let shared = SearchWindowRegistry()
    private weak var field: NSWindow?
    private weak var results: NSWindow?

    func register(field: NSWindow, results: NSWindow) {
        self.field = field
        self.results = results
    }

    func contains(_ window: NSWindow) -> Bool {
        window === field || window === results
    }

    var fieldFrame: NSRect? { field?.frame }

    var fieldIsVisible: Bool { field?.isVisible ?? false }

    var resultsFrame: NSRect? { results?.frame }

    func resignFieldFocus() { field?.makeFirstResponder(nil) }

    var homeFieldFrame: (@MainActor () -> NSRect?)?
}

@MainActor
final class SearchPanelController {
    private let panel: NSPanel
    private let results: SearchResultsPanelController
    var isKeyWindow: Bool { panel.isKeyWindow }

    var isVisible: Bool { panel.isVisible }
    private let model: AppModel
#if DEBUG
    private var hasValidatedPreview = false
#endif
    private var showObserver: NSObjectProtocol?
    private var toggleObserver: NSObjectProtocol?
    private var focusObserver: NSObjectProtocol?
    private var homeObserver: NSObjectProtocol?

    private var dragEndMonitor: Any?

    init(model: AppModel) {
        self.model = model
        panel = SearchPanel(contentRect: NSRect(x: 0, y: 0, width: 680, height: SearchLayout.searchHeight),
                            styleMask: [.borderless], backing: .buffered, defer: false)
        if AppEnvironment.isPreview, let width = ProcessInfo.processInfo.environment["FF_UI_WIDTH"].flatMap(Double.init) {
            panel.setContentSize(NSSize(width: min(900, max(640, width)), height: SearchLayout.searchHeight))
        }
        panel.title = "闪寻"
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.minSize = NSSize(width: 640, height: SearchLayout.searchHeight)
        panel.maxSize = NSSize(width: 900, height: SearchLayout.searchHeight + 38)
        panel.appearance = AppEnvironment.previewAppearance
        let host = TransparentHostingView(rootView: SearchView(model: model))
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = host

        results = SearchResultsPanelController(model: model)
        results.onLayoutNeeded = { [weak self] in self?.layoutForResults() }

        results.onVisibilityChanged = { [weak self] visible in
            self?.syncWindowGroup(resultsVisible: visible)
        }
        SearchWindowRegistry.shared.register(field: panel, results: results.panel)

        SearchWindowRegistry.shared.homeFieldFrame = { [weak self] in self?.homeFrame }

        if let screen = NSScreen.main {
            let frame = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: frame.midX - panel.frame.width / 2, y: frame.maxY - frame.height * 0.28 - SearchLayout.searchHeight))
            homeOrigin = panel.frame.origin
        }
#if DEBUG

        if AppEnvironment.isPreview,
           let y = ProcessInfo.processInfo.environment["FF_UI_FIELD_Y"].flatMap(Double.init) {
            panel.setFrameOrigin(NSPoint(x: panel.frame.origin.x, y: y))
            homeOrigin = panel.frame.origin
        }
#endif
        showObserver = NotificationCenter.default.addObserver(forName: .showFlashFind2, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.show() }
        }
        toggleObserver = NotificationCenter.default.addObserver(forName: .toggleFlashFind2, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.toggle() }
        }

        focusObserver = NotificationCenter.default.addObserver(forName: .focusFlashFindField, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.focusField() }
        }
        hideObserver = NotificationCenter.default.addObserver(forName: .flashFindPanelHidden, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.removeClickOutsideMonitor() }
        }

        model.hidePanel = { [weak self] in

            self?.snapHome()
            self?.panel.orderOut(nil)
            self?.results.hide()

            self?.syncWindowGroup(resultsVisible: false)
        }

        model.showPanel = { [weak self] in self?.show() }

        model.commitFieldPosition = { [weak self] in self?.commitFieldHome() }

        homeObserver = NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification,
                                                             object: panel, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.rememberHome()
                guard PointerButton.isDown else { return }
                DragFrameTrace.record("FIELD_DID_MOVE",
                                      field: self.panel.frame.origin,
                                      results: self.results.panel.frame.origin,
                                      note: "attached=\(self.windowGroupAttached)")
                DragFrameTrace.sampleWindowServer(fieldNumber: self.panel.windowNumber,
                                                 resultsNumber: self.results.panel.windowNumber)
            }
        }

        dragEndMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseUp]) { [weak self] event in
            MainActor.assumeIsolated {
                self?.settleLayoutAfterDrag()
                DragFrameTrace.record("MOUSE_UP")
                DragFrameTrace.flush()
            }
            return event
        }
    }

    func toggle() {
        if let modal = NSApplication.shared.modalWindow ?? panel.attachedSheet {
            NSApplication.shared.activate(ignoringOtherApps: true); modal.makeKeyAndOrderFront(nil); return
        }
        if panel.isVisible && panel.isKeyWindow { model.hideSearch() }
        else { NotificationCenter.default.post(name: .showFlashFind2, object: nil) }
    }

    private var clickMonitor: Any?
    private var localClickMonitor: Any?

    private var globalClickMonitor: Any?
    private var resignObserver: NSObjectProtocol?
    private var hideObserver: NSObjectProtocol?

    private func installClickOutsideMonitor() {
        guard clickMonitor == nil else { return }

        let handle: (NSEvent) -> Void = { [weak self] _ in
            MainActor.assumeIsolated {
                guard let snapshot = self?.makeClickOutsideSnapshot() else { return }
                Task { @MainActor in self?.dismissIfClickOutside(snapshot) }
            }
        }
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown], handler: handle)
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { event in
            handle(event)
            return event
        }

        resignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshGlobalMonitor() }
        }
        refreshGlobalMonitor()
    }

    private func makeClickOutsideSnapshot() -> SearchClickOutside.Snapshot {
        let point = NSEvent.mouseLocation

        let ownVisibleFrames = NSApp.windows
            .filter { $0 !== panel && $0.isVisible && $0.canBecomeKey }
            .map(\.frame)
        // 系统授权弹窗在位时续期宽限窗：用户输密码/点「允许」期间的任何点击都不该收起浮窗。
        if ScreenOverlayProbe.hasVisibleSystemPrompt() {
            SystemPromptGuard.shared.noteExternalPrompt()
        }
        return SearchClickOutside.Snapshot(
            click: point,
            field: panel.frame,
            otherVisibleWindows: ownVisibleFrames,
            overlayBlocksDismissal: ScreenOverlayProbe.blocksDismissal(at: point),

            systemPromptBlocksDismissal: SystemPromptGuard.shared.blocksDismissal)
    }

    private func refreshGlobalMonitor() {
        guard clickMonitor != nil || localClickMonitor != nil else { return }
        if let existing = globalClickMonitor { NSEvent.removeMonitor(existing); globalClickMonitor = nil }
        guard !NSApp.isActive else { return }
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let snapshot = self?.makeClickOutsideSnapshot() else { return }
                Task { @MainActor in self?.dismissIfClickOutside(snapshot) }
            }
        }
    }

    private func dismissIfClickOutside(_ snapshot: SearchClickOutside.Snapshot) {
        guard panel.isVisible else { return }
        guard SearchClickOutside.shouldDismiss(snapshot) else { return }
        model.hideSearch()
    }

    private func removeClickOutsideMonitor() {
        if let monitor = clickMonitor { NSEvent.removeMonitor(monitor) }
        if let monitor = localClickMonitor { NSEvent.removeMonitor(monitor) }
        if let monitor = globalClickMonitor { NSEvent.removeMonitor(monitor) }
        if let observer = resignObserver { NotificationCenter.default.removeObserver(observer) }
        clickMonitor = nil; localClickMonitor = nil; globalClickMonitor = nil; resignObserver = nil
    }

    func bringForward(showIfHidden: Bool) {
        if !panel.isVisible {
            guard showIfHidden else { return }
            show()
            return
        }
        NSApplication.shared.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    func show() {
        model.showSearch()

        model.showSearchHintsIfNeeded()
        installClickOutsideMonitor()

        snapHome()
        if TourRunner.shared.running {

            panel.orderFrontRegardless()
        } else if AppEnvironment.isPreview, ProcessInfo.processInfo.environment["FF_UI_PASSIVE"] == "1" {
            panel.orderFrontRegardless()
        } else {
            NSApplication.shared.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
        }

        results.beginSession()
        results.refreshVisibility(hasContent: model.hasSearchContent)

        syncWindowGroup(resultsVisible: model.hasSearchContent)
        layoutForResults()
        panel.invalidateShadow()

        model.probeDevicePresence()
#if DEBUG
        if AppEnvironment.isPreview {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                self?.writePreviewEvidence()
                if ProcessInfo.processInfo.environment["FF_UI_VALIDATE"] == "1", let self, !self.hasValidatedPreview {
                    self.hasValidatedPreview = true
                    PreviewInteractionValidation.run(panel: self.panel, model: self.model)
                }
            }
        }
#endif
    }

    private var windowGroupAttached: Bool { results.panel.parent === panel }

    private var deferredLayout = false

    private func syncWindowGroup(resultsVisible: Bool) {
        let attached = windowGroupAttached
        if WindowGroupPolicy.shouldAttach(resultsVisible: resultsVisible, isAttached: attached) {
            panel.addChildWindow(results.panel, ordered: .above)
            DragFrameTrace.record("ATTACH",
                                  field: panel.frame.origin,
                                  results: results.panel.frame.origin,
                                  note: "ok=\(windowGroupAttached)")
        } else if WindowGroupPolicy.shouldDetach(resultsVisible: resultsVisible, isAttached: attached) {
            panel.removeChildWindow(results.panel)
            DragFrameTrace.record("DETACH",
                                  field: panel.frame.origin,
                                  results: results.panel.frame.origin)
        }

        if resultsVisible, !windowGroupAttached {
            DragFrameTrace.record("ATTACH_FAILED",
                                  note: "fallbackAllowed=\(WindowGroupPolicy.shouldFollowByNotification(isAttached: false))")
        }
    }

    private func settleLayoutAfterDrag() {
        guard deferredLayout else { return }
        deferredLayout = false
        DragFrameTrace.record("SETTLE",
                              field: panel.frame.origin,
                              results: results.panel.frame.origin,
                              note: "attached=\(windowGroupAttached)")
        layoutForResults(animated: false, allowDefer: false)
    }

    private var homeOrigin: NSPoint?

    var homeFrame: NSRect? {
        guard let homeOrigin else { return nil }
        var frame = panel.frame
        frame.origin = homeOrigin
        return frame
    }

    private var fieldLift: CGFloat = 0

    private func layoutForResults(animated: Bool = true, allowDefer: Bool = true) {

        if allowDefer && WindowGroupPolicy.shouldDeferAutoLayout(pointerDown: PointerButton.isDown) {
            deferredLayout = true
            return
        }
        guard panel.isVisible, let screen = visibleFrame(for: panel.frame) else { return }

        syncWindowGroup(resultsVisible: results.panel.isVisible)

        guard results.panel.isVisible else { restoreHome(); return }
        let home = homeOrigin ?? panel.frame.origin

        let base = fieldLift > 0 ? home : panel.frame.origin

        let plan = SearchWindowLift.plan(field: NSRect(origin: base, size: panel.frame.size),
                                         resultsHeight: results.panel.frame.height,
                                         gap: SearchModuleLayout.moduleGap,
                                         screen: screen)

        fieldLift = plan.lifted
        var fieldFrame = panel.frame
        fieldFrame.origin.y = plan.fieldY
        if animated {

            let relocating = plan.lifted > 0
            animate(panel, to: fieldFrame) { [weak self] in
                guard relocating else { return }
                self?.layoutForResults(animated: false, allowDefer: false)
            }
        } else {
            panel.setFrame(fieldFrame, display: false)
        }
        var resultsFrame = results.panel.frame
        resultsFrame.origin = NSPoint(x: fieldFrame.minX, y: plan.resultsY)

        if abs(resultsFrame.size.width - fieldFrame.width) > 0.5 {
            resultsFrame.size.width = fieldFrame.width
        }
        results.place(resultsFrame, animated: animated)
    }

    private func restoreHome() {
        guard fieldLift > 0, let home = homeOrigin else { return }
        fieldLift = 0

        if panel.isVisible, panel.frame.origin != home {
            var frame = panel.frame
            frame.origin = home
            animate(panel, to: frame)
        }
        if results.panel.isVisible {
            var resultsFrame = results.panel.frame
            resultsFrame.origin = NSPoint(x: home.x,
                                          y: home.y - SearchModuleLayout.moduleGap - resultsFrame.height)
            results.place(resultsFrame, animated: true)
        }
    }

    private func commitFieldHome() {
        guard panel.isVisible else { return }
        homeOrigin = panel.frame.origin
        fieldLift = 0
    }

    private func snapHome() {
        guard let home = homeOrigin else { return }
        fieldLift = 0
        guard panel.frame.origin != home else { return }
        var frame = panel.frame
        frame.origin = home
        panel.setFrame(frame, display: false)
    }

    private func rememberHome() {
        guard panel.isVisible, PointerButton.isDown else { return }

        fieldLift = 0
        homeOrigin = panel.frame.origin

    }

    private func visibleFrame(for frame: NSRect) -> CGRect? {
        (NSScreen.screens.first { $0.frame.intersects(frame) } ?? NSScreen.main)?.visibleFrame
    }

    private func animate(_ window: NSWindow, to frame: NSRect, completion: (() -> Void)? = nil) {
        guard window.isVisible else { window.setFrame(frame, display: false); completion?(); return }
        NSAnimationContext.runAnimationGroup { context in
            SearchPanelAnimation.apply(context)

            window.animator().setFrame(frame, display: false)
        } completionHandler: { completion?() }
    }

    private func focusField() {
        guard panel.isVisible else { return }

        guard !TourRunner.shared.running else { return }
        NSApplication.shared.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

#if DEBUG

    private static func dragProbes(panel: NSPanel, results: NSPanel?) -> [[String: Any]] {
        var output: [[String: Any]] = []
        func probe(_ window: NSPanel, _ label: String, _ name: String, _ point: NSPoint) {
            guard let host = window.contentView else { return }
            let hit = host.hitTest(point)
            output.append([
                "window": label,
                "name": name,
                "point": [Int(point.x), Int(point.y)],
                "hit": hit.map { String(describing: type(of: $0)) } ?? "nil",
                "canMoveWindow": hit?.mouseDownCanMoveWindow ?? false,
                "hostCanMoveWindow": host.mouseDownCanMoveWindow,
            ])
        }
        if let host = panel.contentView {
            let size = host.bounds.size
            probe(panel, "field", "field-leading-padding",
                  NSPoint(x: 6, y: size.height - SearchLayout.searchHeight / 2))
            probe(panel, "field", "field-trailing-padding",
                  NSPoint(x: size.width - 4, y: size.height / 2))
        }
        if let results, let host = results.contentView {
            let size = host.bounds.size

            probe(results, "results", "type-bar-leading-padding",
                  NSPoint(x: 4, y: size.height - SearchModuleLayout.typeBarHeight / 2))
            probe(results, "results", "status-bar-left", NSPoint(x: 6, y: 6))
        }
        return output
    }

    private static func dismissProbe(points: [String: NSPoint]) -> [String: Bool] {
        points.mapValues { ScreenOverlayProbe.blocksDismissal(at: $0) }
    }

    private func writePreviewEvidence() {        let root = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("Evidence", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let screenHeight = NSScreen.screens.first?.frame.maxY ?? panel.frame.maxY

        var captureFrame = panel.frame
        if results.panel.isVisible { captureFrame = captureFrame.union(results.panel.frame) }
        let record: [String: Any] = [
            "windowNumber": panel.windowNumber,
            "resultsWindowNumber": results.panel.isVisible ? results.panel.windowNumber : 0,
            "screenRect": [Int(captureFrame.minX - 24), Int(screenHeight - captureFrame.maxY - 24), Int(captureFrame.width + 48), Int(captureFrame.height + 48)],
            "windowSize": [panel.frame.width, panel.frame.height],
            "resultsWindowSize": [results.panel.frame.width, results.panel.frame.height],
            "resultsWindowOrigin": [results.panel.frame.minX, results.panel.frame.minY],
            "resultsWindowOffset": results.panel.frame.minY - (panel.frame.minY - SearchModuleLayout.moduleGap),
            "resultsUserMoved": results.userMoved,

            "resultsMoveTrace": results.moveTrace,

            "fieldOrigin": [panel.frame.minX, panel.frame.minY],
            "homeOriginY": homeOrigin?.y ?? -1,
            "fieldLift": fieldLift,
            "windowOpaque": panel.isOpaque,
            "hostingOpaque": false,
            "material": String(describing: type(of: panel.contentView!)),
            "glassClassAvailable": NSClassFromString("NSGlassEffectView") != nil,
            "preview": true,
            "backdrop": ProcessInfo.processInfo.environment["FF_UI_DESKTOP"] == "1" ? "temporary native window displaying the system desktop wallpaper" : "actual windows behind panel",
            "desktopImageAvailable": NSScreen.main.flatMap { NSWorkspace.shared.desktopImageURL(for: $0) }.flatMap { NSImage(contentsOf: $0) } != nil,
            "query": model.query,
            "resultCount": model.results.count,

            "matchedResultCount": model.matchedResultCount,
            "appearance": panel.effectiveAppearance.name.rawValue,
            "keyWindow": panel.isKeyWindow,
            "resultsIsKeyWindow": results.panel.isKeyWindow,
            "firstResponder": panel.firstResponder.map { String(describing: type(of: $0)) } ?? "none",
            "roundedMaterialMask": (panel.contentView as? NSVisualEffectView)?.maskImage != nil,
            "mainMenuTitles": NSApplication.shared.mainMenu?.items.map(\.title) ?? [],
            "sheetAttached": panel.attachedSheet != nil,
            "sheetSize": panel.attachedSheet.map { [$0.frame.width, $0.frame.height] } ?? [],

            "dragProbes": Self.dragProbes(panel: panel, results: results.panel.isVisible ? results.panel : nil),
            "cacheRoot": AppEnvironment.previewRoot.path,
            "networkEnabled": model.enabled,
            "hoverForced": PreviewHover.isForced,

            "dismissProbe": Self.dismissProbe(points: [
                "screenCenter": NSPoint(x: (NSScreen.main?.frame.midX ?? 0),
                                        y: (NSScreen.main?.frame.midY ?? 0)),
                "desktopCorner": NSPoint(x: (NSScreen.main?.frame.minX ?? 0) + 20,
                                         y: (NSScreen.main?.frame.minY ?? 0) + 20),
                "fieldCenter": NSPoint(x: panel.frame.midX, y: panel.frame.midY),
            ])
        ]
        if let data = try? JSONSerialization.data(withJSONObject: record, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: root.appendingPathComponent("current-window.json"), options: .atomic)
        }
    }
#endif

    deinit {
        if let showObserver { NotificationCenter.default.removeObserver(showObserver) }
        if let toggleObserver { NotificationCenter.default.removeObserver(toggleObserver) }
        if let focusObserver { NotificationCenter.default.removeObserver(focusObserver) }
        if let hideObserver { NotificationCenter.default.removeObserver(hideObserver) }
        if let homeObserver { NotificationCenter.default.removeObserver(homeObserver) }
        if let dragEndMonitor { NSEvent.removeMonitor(dragEndMonitor) }
        Self.tearDown(global: globalClickMonitor,
                       local: localClickMonitor,
                       marker: clickMonitor,
                       observer: resignObserver)
    }

    private nonisolated static func tearDown(global: Any?, local: Any?, marker: Any?, observer: NSObjectProtocol?) {
        if let monitor = global { NSEvent.removeMonitor(monitor) }
        if let monitor = local { NSEvent.removeMonitor(monitor) }
        if let monitor = marker { NSEvent.removeMonitor(monitor) }
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }
}

struct SearchPanelSizing: NSViewRepresentable {
    let height: CGFloat
    let animate: Bool
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async { [weak view] in
            guard let panel = view?.window as? NSPanel, abs(panel.frame.height - height) > 0.5,
                  panel.attachedSheet == nil else { return }
            var frame = panel.frame
            frame.origin.y += frame.height - height
            frame.size.height = height
            if animate && panel.isVisible {
                NSAnimationContext.runAnimationGroup { context in
                    SearchPanelAnimation.apply(context)

                    panel.animator().setFrame(frame, display: false)
                }
            } else {
                panel.setFrame(frame, display: true)
            }
            panel.invalidateShadow()
        }
    }
}
