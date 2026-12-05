import AppKit
import SwiftUI
import FlashFindCore

struct SearchResultsPanelView: View {
    @ObservedObject var model: AppModel

    let onLayoutNeeded: () -> Void

    let onVisibilityChanged: (Bool) -> Void

    let onWillShow: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var style: SearchGlassStyle {
        SearchGlass.style(reduceTransparency: reduceTransparency)
    }

    private var hasQuery: Bool { !model.effectiveTourQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var pending: Bool { hasQuery && !model.canUseDisplayedResults && model.searchFailure == nil }
    private var visibleResults: [SearchResult] {
        hasQuery && model.searchFailure == nil ? model.results : (model.canUseDisplayedResults ? model.results : [])
    }
    private var showsStatus: Bool { !visibleResults.isEmpty || !model.searchWarnings.isEmpty || model.remoteSearchPending }

    private var context: SearchResultsContext {
        SearchResultsContext(hasQuery: hasQuery,
                             results: visibleResults,
                             pending: pending,
                             showsStatus: showsStatus)
    }

    private var isVisible: Bool { model.hasSearchContent }

    private var expandedHeight: CGFloat {
        SearchModuleLayout.resultsListHeight(rowHeight: SearchLayout.rowHeight)
    }

    private var openFailureBannerHeight: CGFloat {
        model.openFailure == nil ? 0 : SearchLayout.openFailureBannerHeight
    }

    private var contentModuleHeight: CGFloat {
        SearchModuleLayout.typeBarHeight + expandedHeight + openFailureBannerHeight
    }

    var body: some View {
        SearchResultsModule(model: model,
                            context: context,
                            style: style,

                            leaveSearchField: {},
                            openSettings: openSettings,
                            selectType: { model.selectTypeBarSegment($0) },
                            pin: { model.pinCurrentResults() })
        .frame(maxWidth: .infinity)
        .frame(height: contentModuleHeight)
        .background(SearchPanelSizing(height: contentModuleHeight, animate: !reduceMotion).frame(width: 0, height: 0))
        .background(SearchResultsPanelVisibility(visible: isVisible,
                                                onLayoutNeeded: onLayoutNeeded,
                                                onVisibilityChanged: onVisibilityChanged,
                                                onWillShow: onWillShow)
            .frame(width: 0, height: 0))
    }

    private func openSettings() {
        NSApp.activate(ignoringOtherApps: true)
        SettingsWindow.shared.show(model: model, page: .search)
    }
}

private struct SearchResultsPanelVisibility: NSViewRepresentable {
    let visible: Bool
    let onLayoutNeeded: () -> Void
    let onVisibilityChanged: (Bool) -> Void

    let onWillShow: () -> Void

    final class Coordinator {
        var lastVisible: Bool?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        let changed = context.coordinator.lastVisible != visible
        context.coordinator.lastVisible = visible

        DispatchQueue.main.async {
            guard let panel = view.window as? NSPanel else { return }
            if visible {
                onWillShow()
                panel.orderFront(nil)
            } else if panel.isVisible {
                panel.orderOut(nil)
            } else {
                return
            }
            if changed {

                onVisibilityChanged(visible)
                onLayoutNeeded()
            }
        }
    }
}

@MainActor
final class SearchResultsPanelController {
    let panel: NSPanel
    private let model: AppModel

    private var isPlacing = false

    private var hasPlacedOnce = false

    private var justAppeared = false

    private(set) var userMoved = false
#if DEBUG

    private(set) var moveTrace: [[Int]] = []
#endif
    private var observers: [NSObjectProtocol] = []

    init(model: AppModel) {
        self.model = model

        let fixedHeight = SearchModuleLayout.resultsModuleHeight(rowHeight: SearchLayout.rowHeight)
        panel = SearchResultsPanel(contentRect: NSRect(x: 0, y: 0, width: 680, height: fixedHeight),
                                   styleMask: [.borderless], backing: .buffered, defer: false)
        if AppEnvironment.isPreview, let width = ProcessInfo.processInfo.environment["FF_UI_WIDTH"].flatMap(Double.init) {
            panel.setContentSize(NSSize(width: min(900, max(640, width)), height: fixedHeight))
        }
        panel.title = "闪寻"
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground =
            WindowGroupPolicy.mayDragResultsWindowIndependently(isPinnedSnapshot: false)
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.minSize = NSSize(width: 640, height: SearchModuleLayout.typeBarHeight)
        panel.maxSize = NSSize(width: 900, height: 620)
        panel.appearance = AppEnvironment.previewAppearance
        let host = NSHostingView(rootView: SearchResultsPanelView(model: model,
                                                                  onLayoutNeeded: { [weak self] in
            self?.onLayoutNeeded?()
        }, onVisibilityChanged: { [weak self] visible in
            self?.onVisibilityChanged?(visible)
        }, onWillShow: { [weak self] in

            self?.justAppeared = true
        }))
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = host
        observe()
    }

    var onLayoutNeeded: (() -> Void)?

    var onVisibilityChanged: ((Bool) -> Void)?

    func beginSession() {
        userMoved = false
    }

    func refreshVisibility(hasContent: Bool) {
        if hasContent {
            show()
        } else {
            hide()
        }
    }

    func place(_ frame: NSRect, animated: Bool) {
        guard frame != panel.frame else { return }

        let jump = hypot(frame.origin.x - panel.frame.origin.x,
                         frame.origin.y - panel.frame.origin.y)
        let tooFarToAnimate = jump > 120
        let appeared = justAppeared
        justAppeared = false
        let firstPlacement = !hasPlacedOnce
        hasPlacedOnce = true
        isPlacing = true
        if animated && !firstPlacement && !tooFarToAnimate && !appeared && panel.isVisible {
            NSAnimationContext.runAnimationGroup { context in
                SearchPanelAnimation.apply(context)

                panel.animator().setFrame(frame, display: false)
            } completionHandler: { [weak self] in
                Task { @MainActor in self?.isPlacing = false }
            }
        } else {
            panel.setFrame(frame, display: false)
            DispatchQueue.main.async { [weak self] in self?.isPlacing = false }
        }
    }

    func show() {
        guard !panel.isVisible else { return }

        justAppeared = true
        panel.orderFront(nil)
    }

    func hide() {
        guard panel.isVisible else { return }
        let wasKey = panel.isKeyWindow
        panel.orderOut(nil)

        if wasKey { NotificationCenter.default.post(name: .focusFlashFindField, object: nil) }
    }

    private func observe() {
        let center = NotificationCenter.default

        observers.append(center.addObserver(forName: NSWindow.didMoveNotification,
                                            object: panel, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let dragging = PointerButton.isDown
#if DEBUG
                self.moveTrace.append([self.isPlacing ? 1 : 0, dragging ? 1 : 0])
                if self.moveTrace.count > 12 { self.moveTrace.removeFirst() }
#endif

                if WindowDragIntent.isUserDrag(pointerDown: dragging, autoPlaced: self.isPlacing) {
                    self.userMoved = true
                }
                if dragging {
                    DragFrameTrace.record("RESULTS_DID_MOVE",
                                          results: self.panel.frame.origin,
                                          note: "attached=\(self.panel.parent != nil)")
                }
            }
        })

        observers.append(center.addObserver(forName: NSWindow.didResizeNotification,
                                            object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.onLayoutNeeded?() }
        })
        observers.append(center.addObserver(forName: NSWindow.didBecomeKeyNotification,
                                            object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.setKeyFlag(true) }
        })
        observers.append(center.addObserver(forName: NSWindow.didResignKeyNotification,
                                            object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.setKeyFlag(false) }
        })
    }

    private func setKeyFlag(_ isKey: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.model.resultsWindowIsKey != isKey else { return }
            self.model.resultsWindowIsKey = isKey
        }
    }

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }
}

private final class SearchResultsPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown {
            MainActor.assumeIsolated {
                DragFrameTrace.record("RESULTS_MOUSE_DOWN",
                                      results: self.frame.origin,
                                      note: "movable=\(self.isMovableByWindowBackground)")
            }
        }
        super.sendEvent(event)
    }
}
