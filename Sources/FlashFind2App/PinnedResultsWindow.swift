import AppKit
import SwiftUI
import FlashFindCore

struct PinnedResultsView: View {
    let snapshot: PinnedResults
    @ObservedObject var model: AppModel

    let height: CGFloat
    let close: () -> Void

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var hoveredID: SearchResult.ID?

    @State private var fileType: SearchFileTypeCatalog.FileType?
    @State private var location: SearchTarget

    init(snapshot: PinnedResults, model: AppModel, height: CGFloat, close: @escaping () -> Void) {
        self.snapshot = snapshot
        self.model = model
        self.height = height
        self.close = close
        _fileType = State(initialValue: snapshot.fileType)
        _location = State(initialValue: snapshot.location)
    }

    private var style: SearchGlassStyle {
        SearchGlass.style(reduceTransparency: reduceTransparency)
    }

    private var rows: [SearchResult] { snapshot.rows(fileType: fileType, location: location) }

    private var sidebarEntries: [SearchSidebar.Entry] { model.sidebarEntries }
    private var sidebarSelectionID: String? {
        SearchSidebar.selectedID(for: location, in: sidebarEntries)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            SearchResultsToolbar(fileType: fileType,
                                 selectType: selectType,
                                 style: style,
                                 canPin: false,
                                 pin: nil)
            HStack(spacing: 0) {
                SearchResultsSidebar(entries: sidebarEntries,
                                     selectedID: sidebarSelectionID,
                                     style: style,
                                     select: selectSidebarEntry(at:))
                Rectangle()
                    .fill(Color(nsColor: .separatorColor).opacity(0.55))
                    .frame(width: SearchModuleLayout.sidebarDividerWidth)
                    .frame(maxHeight: .infinity)
                    .accessibilityHidden(true)
                list
            }
        }
        .frame(width: SearchModuleLayout.pinnedWidth, height: height)
        .searchModuleSurface(style)

        .accessibilityElement(children: .contain)
        .accessibilityLabel("钉住的搜索结果：\(snapshot.title)，\(snapshot.countText(matching: rows.count))")
    }

    private func selectType(_ id: String) {
        let next = SearchTypeBar.fileType(for: id)
        guard next != fileType else { return }
        fileType = next
    }

    private func selectSidebarEntry(at index: Int) {
        guard sidebarEntries.indices.contains(index) else { return }
        let next = sidebarEntries[index].target
        guard next != location else { return }
        location = next
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "pin.fill")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(snapshot.title)
                .ffFont(.pinnedTitle)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            Text(snapshot.countText(matching: rows.count))
                .ffFont(.pinnedCount).monospacedDigit()
                .foregroundStyle(.secondary)
                .fixedSize()
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("关闭（⌘W）")
            .accessibilityLabel("关闭")
        }
        .padding(.leading, SearchModuleLayout.fieldInset)
        .padding(.trailing, SearchModuleLayout.fieldInset - 8)
        .frame(height: SearchModuleLayout.pinnedHeaderHeight)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color(nsColor: .separatorColor).opacity(0.45))
                .frame(height: 0.5)
        }
    }

    @ViewBuilder private var list: some View {
        if rows.isEmpty {

            Text("这一批结果里没有符合当前筛选的文件")
                .ffFont(.pinnedEmpty)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.vertical, SearchModuleLayout.pinnedListPadding)
        } else {

            let rowNow = Date()
            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(rows) { result in
                        row(result, now: rowNow)
                    }
                }
                .padding(.vertical, SearchModuleLayout.pinnedListPadding)
            }
            .scrollIndicators(.automatic)
        }
    }

    private func row(_ result: SearchResult, now: Date) -> some View {
        SearchResultRow(result: result,
                        isSelected: false,
                        style: style,
                        isHovered: hoveredID == result.id,
                        ageText: ResultAgeText.relative(modified: result.modifiedDate, now: now))
            .background {

                if hoveredID == result.id, style == .glass {
                    RoundedRectangle(cornerRadius: SearchModuleLayout.rowLensRadius, style: .continuous)
                        .fill(.primary.opacity(0.06))
                        .padding(.horizontal, SearchModuleLayout.rowLensInset)
                        .padding(.vertical, 2)
                }
            }
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { hoveredID = result.id }
                else if hoveredID == result.id { hoveredID = nil }
            }
            .onTapGesture(count: 2) { model.openPinned(result) }
            .contextMenu { ResultContextMenu(result: result, pinned: true, model: model) }
    }
}

@MainActor
final class PinnedResultsWindows {
    static let shared = PinnedResultsWindows()

    private var panels: [UUID: NSPanel] = [:]

    private var order: [UUID] = []
    private weak var model: AppModel?
    private var keyMonitor: Any?

    @discardableResult
    func present(_ snapshot: PinnedResults, model: AppModel, near anchor: NSRect?) -> NSRect? {
        guard !snapshot.isEmpty, panels[snapshot.id] == nil else { return nil }
        self.model = model

        let intrinsic = snapshot.windowHeight(rowCount: snapshot.rows.count,
                                              rowHeight: SearchLayout.rowHeight)

        let offset = CGFloat(order.count % 6) * 26
        let visible = anchor.flatMap { anchor in
            (NSScreen.screens.first { $0.visibleFrame.intersects(anchor) } ?? NSScreen.main)?.visibleFrame
        } ?? NSScreen.main?.visibleFrame

        var size: NSSize
        var origin: NSPoint
        if let anchor, let visible {
            let plan = PinnedWindowPlacement.plan(field: anchor,
                                                  intrinsicHeight: intrinsic,
                                                  rowHeight: SearchLayout.rowHeight,
                                                  offset: offset,
                                                  screen: visible)

            let frame = PinnedWindowPlacement.frame(field: anchor, plan: plan,
                                                    width: SearchModuleLayout.pinnedWidth,
                                                    offset: offset)
            size = frame.size
            origin = frame.origin
        } else if let visible {

            let height = min(intrinsic, visible.height - PinnedWindowPlacement.margin * 2)
            size = NSSize(width: SearchModuleLayout.pinnedWidth, height: height)
            origin = NSPoint(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2)
        } else {
            size = NSSize(width: SearchModuleLayout.pinnedWidth, height: intrinsic)
            origin = .zero
        }

        origin.x = clampedX(origin.x, y: origin.y, size: size)
        let panel = makePanel(for: snapshot, model: model, height: size.height)

        let finalFrame = NSRect(origin: origin, size: size)
        panel.setFrame(finalFrame, display: false)

        panel.contentView?.layoutSubtreeIfNeeded()
        panels[snapshot.id] = panel
        order.append(snapshot.id)
        installKeyMonitorIfNeeded()
        if TourRunner.shared.running {

            panel.orderFrontRegardless()
        } else {
            NSApplication.shared.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
        }
        return finalFrame
    }

    func close(_ id: UUID) {
        guard let panel = panels.removeValue(forKey: id) else { return }
        order.removeAll { $0 == id }
        panel.orderOut(nil)
        panel.close()
        if panels.isEmpty { removeKeyMonitor() }
    }

    func closeAll() {
        for id in order { close(id) }
    }

    var openIDs: [UUID] { order }

    var count: Int { panels.count }

    var topMostFrame: NSRect? { order.last.flatMap { panels[$0]?.frame } }

    var topMostID: UUID? { order.last }

    func setTourPresentation(_ active: Bool, id: UUID) {
        guard let panel = panels[id] else { return }
        panel.level = active ? NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue) : .floating
        panel.ignoresMouseEvents = active
        if active { panel.orderFrontRegardless() }
    }

    #if DEBUG

    func demoMovePanelsAboveField() {
        guard AppEnvironment.isPreview,
              let anchor = SearchWindowRegistry.shared.fieldFrame else { return }
        for panel in panels.values {
            let frame = NSRect(x: anchor.minX,
                               y: anchor.maxY + SearchModuleLayout.moduleGap,
                               width: panel.frame.width, height: panel.frame.height)
            panel.setFrame(frame, display: true)
        }
    }
    #endif

    private func makePanel(for snapshot: PinnedResults, model: AppModel, height: CGFloat) -> NSPanel {
        let panel = PinnedResultsPanel(contentRect: NSRect(x: 0, y: 0,
                                                           width: SearchModuleLayout.pinnedWidth,
                                                           height: height),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear

        panel.hasShadow = false
        panel.level = .floating

        panel.hidesOnDeactivate = false

        panel.isMovableByWindowBackground =
            WindowGroupPolicy.mayDragResultsWindowIndependently(isPinnedSnapshot: true)
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.appearance = AppEnvironment.previewAppearance
        panel.title = snapshot.title
        let root = PinnedResultsView(snapshot: snapshot, model: model, height: height) { [weak self] in
            self?.close(snapshot.id)
        }
        let host = NSHostingView(rootView: root)
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = host
        return panel
    }

    private func clampedX(_ x: CGFloat, y: CGFloat, size: NSSize) -> CGFloat {
        let probe = NSRect(x: x, y: y, width: size.width, height: size.height)
        let screen = NSScreen.screens.first { $0.visibleFrame.intersects(probe) } ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { return x }
        return min(max(x, frame.minX + 12), frame.maxX - size.width - 12)
    }

    private func installKeyMonitorIfNeeded() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self else { return event }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard flags == .command,
                  event.charactersIgnoringModifiers?.lowercased() == "w",
                  let window = event.window,
                  let id = self.panels.first(where: { $0.value === window })?.key else { return event }
            self.close(id)
            return nil
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }
}

private final class PinnedResultsPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}
