import AppKit
import SwiftUI
import FlashFindCore

private let tourDemoAudioExtensions: Set<String> = ["flac", "mp3"]

private func tourDemoAudioItems() -> [TourDemo.Item] {
    TourDemo.items.filter {
        tourDemoAudioExtensions.contains(($0.name as NSString).pathExtension.lowercased())
    }
}

@MainActor
final class TourDemoSurface {
    static let shared = TourDemoSurface()

    private var fieldPanel: NSPanel?
    private var resultsPanel: NSPanel?
    private var pinnedPanel: NSPanel?
    private var fieldHost: NSHostingView<AnyView>?
    private var resultsHost: NSHostingView<AnyView>?
    private var pinnedHost: NSHostingView<AnyView>?
    private var state = DemoState()
    private var onContinue: (() -> Void)?

    fileprivate struct DemoState {
        var query = ""
        var locationID = "demo:all"
        var typeID = SearchTypeBar.allID
        var selectedRow: Int?
        var pinned = false
    }

    var fieldFrame: NSRect? { fieldPanel?.frame }
    var resultsFrame: NSRect? { resultsPanel?.frame }
    var pinnedFrame: NSRect? { pinnedPanel?.frame }

    private static func frames() -> (field: NSRect, results: NSRect) {
        let width: CGFloat = 680
        let fieldHeight = SearchLayout.searchHeight
        let resultsHeight = SearchModuleLayout.typeBarHeight
            + SearchModuleLayout.resultsListHeight(rowHeight: SearchLayout.rowHeight)
        let screen = NSScreen.main?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let origin = NSPoint(x: screen.midX - width / 2,
                             y: screen.maxY - fieldHeight * 0.28 - fieldHeight)
        let field = NSRect(origin: origin, size: NSSize(width: width, height: fieldHeight))
        let results = NSRect(x: origin.x,
                             y: origin.y - SearchModuleLayout.moduleGap - resultsHeight,
                             width: width, height: resultsHeight)
        return (field, results)
    }

    func show(onContinue: (() -> Void)? = nil) {
        hide()
        state = DemoState()
        self.onContinue = onContinue
        let f = Self.frames()
        fieldHost = NSHostingView(rootView: AnyView(DemoFieldView(state: state, onContinue: onContinue)))
        resultsHost = NSHostingView(rootView: AnyView(DemoResultsView(state: state)))
        fieldPanel = makePanel(frame: f.field, level: .floating, ignoresMouse: onContinue == nil,
                               host: fieldHost!)
        resultsPanel = makePanel(frame: f.results, level: .floating, ignoresMouse: true,
                                 host: resultsHost!)
    }

    func hide() {
        fieldPanel?.orderOut(nil); fieldPanel = nil; fieldHost = nil
        resultsPanel?.orderOut(nil); resultsPanel = nil; resultsHost = nil
        pinnedPanel?.orderOut(nil); pinnedPanel = nil; pinnedHost = nil
        onContinue = nil
    }

    func type(_ text: String) {
        state.query = text
        redraw()
    }

    func selectMusicLocation() {
        state.locationID = "demo:music"
        redraw()
    }

    func selectMusicType() {
        state.typeID = "type:music"
        redraw()
    }

    func selectFirstRow() {
        state.selectedRow = 0
        redraw()
    }

    func pin() {
        state.pinned = true
        redraw()
        guard pinnedPanel == nil else { return }
        let field = fieldFrame ?? Self.frames().field
        let visible = NSScreen.main?.visibleFrame ?? field
        let size = NSSize(width: field.width, height: 3 * SearchLayout.rowHeight + 34)
        let frame = TourDemoGeometry.pinnedWindow(field: field, size: size, visible: visible)
        pinnedHost = NSHostingView(rootView: AnyView(DemoPinnedView(state: state)))
        pinnedPanel = makePanel(frame: frame,
                                level: NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue),
                                ignoresMouse: true, host: pinnedHost!)
    }

    func closePinned() {
        state.pinned = false
        pinnedPanel?.orderOut(nil); pinnedPanel = nil
        redraw()
    }

    private func makePanel(frame: NSRect, level: NSWindow.Level, ignoresMouse: Bool,
                           host: NSHostingView<AnyView>) -> NSPanel {
        let panel = TourDemoPanel(contentRect: frame, styleMask: [.borderless],
                                  backing: .buffered, defer: false)
        panel.level = level
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = ignoresMouse
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        host.frame = NSRect(origin: .zero, size: frame.size)
        panel.contentView = host
        panel.setFrame(frame, display: false)
        panel.orderFrontRegardless()
        return panel
    }

    private func redraw() {
        fieldHost?.rootView = AnyView(DemoFieldView(state: state, onContinue: onContinue))
        resultsHost?.rootView = AnyView(DemoResultsView(state: state))
        pinnedHost?.rootView = AnyView(DemoPinnedView(state: state))
    }
}

private final class TourDemoPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private struct DemoFieldView: View {
    let state: TourDemoSurface.DemoState
    let onContinue: (() -> Void)?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                Text(state.query.isEmpty ? "搜索文件或应用" : state.query)
                    .foregroundStyle(state.query.isEmpty ? .secondary : .primary)
                Spacer(minLength: 4)
                if let onContinue {
                    Button("继续设置") { onContinue() }.controlSize(.small)
                }
            }
            .padding(.horizontal, SearchModuleLayout.fieldInset)
            .frame(height: SearchLayout.searchHeight)
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.primary.opacity(0.10))
        }
        .padding(2)
    }
}

private struct DemoResultsView: View {
    let state: TourDemoSurface.DemoState

    private var rows: [TourDemo.Item] {
        if state.typeID == "type:music" {
            return tourDemoAudioItems()
        }
        return TourDemo.items
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                ForEach(SearchTypeBar.entries) { entry in
                    Text(entry.title)
                        .font(.system(size: 12))
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(entry.id == state.typeID ? Color.accentColor.opacity(0.22) : Color.clear)
                        .clipShape(RoundedRectangle(cornerRadius: SearchModuleLayout.segmentRadius, style: .continuous))
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, SearchModuleLayout.fieldInset)
            .frame(height: SearchModuleLayout.typeBarHeight)

            HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(TourDemo.locations) { entry in
                    HStack(spacing: 4) {
                        Image(systemName: entry.id == state.locationID ? "largecircle.fill.circle" : "circle")
                        VStack(alignment: .leading, spacing: 0) {
                            Text(entry.title).font(.system(size: 12))
                            if let subtitle = entry.subtitle {
                                Text(subtitle).font(.system(size: 10)).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .frame(height: SearchModuleLayout.sidebarRowHeight)
                }
                Spacer(minLength: 0)
            }
            .frame(width: SearchModuleLayout.sidebarWidth)
            .padding(.vertical, 8)
            Divider()
            VStack(spacing: 0) {
                ForEach(rows.indices, id: \.self) { index in
                    let item = rows[index]
                    HStack {
                        Image(systemName: "doc").foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.name).font(.system(size: 13))
                            Text("演示数据").font(.system(size: 10)).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(height: SearchLayout.rowHeight)
                    .background(index == state.selectedRow ? Color.accentColor.opacity(0.18) : Color.clear)
                    .clipShape(RoundedRectangle(cornerRadius: SearchModuleLayout.rowLensRadius, style: .continuous))
                }
                Spacer(minLength: 0)
                HStack {
                    Text("\(rows.count) 项").font(.system(size: 11)).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .frame(height: SearchModuleLayout.resultsStatusBarHeight)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, SearchModuleLayout.resultsListPadding / 2)
            }
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.primary.opacity(0.10))
        }
        .padding(2)
        .overlay(alignment: .topTrailing) {
            Image(systemName: "pin")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .frame(width: ResultsToolbarGeometry.pinButtonSize,
                       height: ResultsToolbarGeometry.pinButtonSize)
                .padding(.trailing, ResultsToolbarGeometry.pinTrailingInset)
                .padding(.top, (SearchModuleLayout.typeBarHeight - ResultsToolbarGeometry.pinButtonSize) / 2)
                .accessibilityHidden(true)
        }
    }
}

private struct DemoPinnedView: View {
    let state: TourDemoSurface.DemoState

    private var rows: [TourDemo.Item] {
        tourDemoAudioItems()
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("钉住的搜索结果：音乐，\(rows.count) 项").font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 0)
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12).frame(height: 34)
            ForEach(rows.indices, id: \.self) { index in
                let item = rows[index]
                HStack {
                    Image(systemName: "doc").foregroundStyle(.secondary)
                    Text(item.name).font(.system(size: 12))
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12).frame(height: SearchLayout.rowHeight)
            }
            Spacer(minLength: 0)
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.primary.opacity(0.10))
        }
        .padding(2)
    }
}
