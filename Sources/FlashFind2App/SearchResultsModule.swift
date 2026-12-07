import SwiftUI
import FlashFindCore

struct SearchResultsContext: Equatable {
    var hasQuery: Bool
    var results: [SearchResult]
    var pending: Bool
    var showsStatus: Bool
}

struct SearchResultsModule: View {
    @ObservedObject var model: AppModel
    let context: SearchResultsContext
    let style: SearchGlassStyle

    let leaveSearchField: () -> Void
    let openSettings: () -> Void

    let selectType: (String) -> Void

    let pin: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var listIsScrolling = false
    @State private var lensPosition: CGFloat = 0
    @State private var lensVisible = false

    @State private var hoveredResultID: SearchResult.ID?

    @State private var pointerInList = false

    @State private var previewSelectionApplied = false

    @State private var previewSweeping = false

    private var hasQuery: Bool { context.hasQuery }
    private var visibleResults: [SearchResult] { context.results }
    private var pending: Bool { context.pending }

    private var showsSidebar: Bool { hasQuery }

    private var pageID: String {
        model.sidebarSelectionID ?? "page:none"
    }

    private var pageTransition: AnyTransition {
        guard !reduceMotion else { return .identity }
        return .asymmetric(insertion: .opacity.combined(with: .offset(y: 10)),
                           removal: .opacity)
    }

    var body: some View {
        VStack(spacing: 0) {

            SearchResultsToolbar(fileType: model.tokenBar.fileType,
                                 selectType: selectType,
                                 style: style,
                                 canPin: !visibleResults.isEmpty,
                                 pin: pin)
            HStack(spacing: 0) {
                if showsSidebar {
                    SearchResultsSidebar(entries: model.sidebarEntries,
                                         selectedID: model.sidebarSelectionID,
                                         style: style,
                                         select: { model.selectSidebarEntry(at: $0) })

                    Rectangle()
                        .fill(Color(nsColor: .separatorColor).opacity(0.55))
                        .frame(width: SearchModuleLayout.sidebarDividerWidth)
                        .frame(maxHeight: .infinity)
                        .accessibilityHidden(true)
                }
                VStack(spacing: 0) {
                    pageStack

                    if let failure = model.openFailure {
                        OpenFailureBanner(failure: failure,
                                          onRetry: { model.retryOpenCurrentResult() },
                                          onConnectInFinder: failure.smbURL.map { url in { model.connectInFinder(url) } },
                                          onDismiss: { model.openFailure = nil })
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .searchModuleSurface(style)
        .onChange(of: model.results) { _ in
            applyPreviewSelectionIfRequested()
            syncLensToSelection()
        }

        .onChange(of: pageID) { _ in
            hoveredResultID = nil
            lensVisible = false
            lensPosition = 0
        }
        .onAppear {
            applyPreviewSelectionIfRequested()
            syncLensToSelection()
            startPreviewLensSweepIfRequested()
        }
    }

    private var pageStack: some View {
        ZStack {
            pageContent
                .id(pageID)
                .transition(pageTransition)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.86),
                   value: pageID)
    }

    @ViewBuilder private var pageContent: some View {
        VStack(spacing: 0) {
            if hasQuery {
                if visibleResults.isEmpty {
                    emptyState.frame(maxHeight: .infinity, alignment: .top)
                } else {
                    resultsList
                }
                if context.showsStatus {
                    SearchStatusBar(message: model.searchFailure ?? model.searchStatusMessage,
                                    count: model.canUseDisplayedResults ? model.results.count : 0,
                                    total: model.canUseDisplayedResults ? model.matchedResultCount : 0,
                                    updating: model.searching || pending, warnings: model.searchWarnings,
                                    canShowMore: model.canUseDisplayedResults && model.canShowMoreResults,
                                    showMore: { model.showMoreResults() },
                                    configureSources: openSettings,
                                    remoteSearchPending: RemoteSearchPrompt.shouldShow(
                                        remoteSearchPending: model.remoteSearchPending,
                                        isSearching: model.searching || pending,
                                        hasFailure: model.searchFailure != nil,
                                        queryAcceptedForNAS: !isBelowNASMinimum),
                                    searchRemote: { model.changedQuery(remote: true, keepLocalResults: true) })
                }
            }
        }
    }

    private var resultsList: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                ZStack(alignment: .topLeading) {

                    if style == .glass {

                        Group {
                            if listIsScrolling { SearchGlassLensScrollFallback() } else { SearchGlassLens() }
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: SearchLayout.rowHeight - 6)
                        .padding(.horizontal, SearchModuleLayout.rowLensInset)
                        .offset(y: lensPosition * SearchLayout.rowHeight + 3)
                        .opacity(lensVisible ? 1 : 0)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }

                    let rowNow = Date()
                    LazyVStack(spacing: 0) {
                        ForEach(Array(visibleResults.enumerated()), id: \.element.id) { index, result in
                            resultRow(result, index: index, now: rowNow)
                        }
                    }
                }
                .padding(.vertical, 6)
            }
            .opacity(model.canUseDisplayedResults || !hasQuery ? 1 : 0.55)
            .background(ScrollActivityObserver { scrolling in

                if listIsScrolling != scrolling { listIsScrolling = scrolling }
            }.frame(width: 0, height: 0))
            .onHover { inside in
                pointerInList = inside
                guard !inside else { return }

                hoveredResultID = nil
                syncLensToSelection()
            }
            .onChange(of: model.selected) { id in
                if let id, model.canUseDisplayedResults { proxy.scrollTo(id) }
                syncLensToSelection()
            }
        }
    }

    private func resultRow(_ result: SearchResult, index: Int, now: Date) -> some View {
        SearchResultRow(result: result,
                        isSelected: model.selected == result.id,
                        style: style,
                        isHovered: hoveredResultID == result.id,
                        lensPosition: lensPosition,
                        lensRow: index,
                        lensActive: style == .glass && lensVisible && !reduceMotion && !listIsScrolling,

                        lensPresence: style == .glass && lensVisible ? 1 : 0,
                        ageText: ResultAgeText.relative(modified: result.modifiedDate, now: now))
            .id(result.id)
            .contentShape(Rectangle())
            .disabled(!model.canUseDisplayedResults)
            .onHover { inside in updateHover(result.id, index: index, inside: inside) }

            .onTapGesture(count: 2) { model.openCurrentResult(result) }
            .onTapGesture(count: 1) { select(result) }
            .contextMenu { ResultContextMenu(result: result, pinned: false, model: model) }
    }

    private func select(_ result: SearchResult) {
        model.selected = result.id
        leaveSearchField()
    }

    private func updateHover(_ id: SearchResult.ID, index: Int, inside: Bool) {
        if inside {
            hoveredResultID = id
            moveLens(to: index)
        } else if hoveredResultID == id {
            hoveredResultID = nil

            guard !pointerInList else { return }
            syncLensToSelection()
        }
    }

    private func moveLens(to index: Int) {
        guard style == .glass else { return }
        let target = CGFloat(index) + previewLensOffset
        if reduceMotion { lensVisible = true; lensPosition = target; return }
        lensVisible = true
        withAnimation(.spring(response: 0.30, dampingFraction: 0.82)) {
            lensPosition = target
        }
    }

    private var previewLensOffset: CGFloat {
        #if DEBUG
        guard AppEnvironment.isPreview,
              let raw = ProcessInfo.processInfo.environment["FF_UI_LENS_OFFSET"],
              let offset = Double(raw) else { return 0 }
        return CGFloat(offset)
        #else
        return 0
        #endif
    }

    private func hideLens() {
        guard lensVisible else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) { lensVisible = false }
    }

    private func syncLensToSelection() {
        guard hoveredResultID == nil else { return }
        guard let selected = model.selected,
              let index = visibleResults.firstIndex(where: { $0.id == selected })
        else { hideLens(); return }
        moveLens(to: index)
    }

    @ViewBuilder private var emptyState: some View {
        if model.searchFailure != nil, !model.searching, !pending {
            VStack(alignment: .leading, spacing: 0) {
                SearchStateView(symbol: "exclamationmark.triangle", title: "搜索暂时不可用",
                                detail: model.searchFailure ?? "")
                Button("打开搜索来源设置") { openSettings() }
                    .padding(.leading, Self.stateLeadingInset).padding(.bottom, 12)
            }
        } else if !searchIsEnabled {
            SearchStateView(symbol: "slider.horizontal.3", title: "搜索来源已关闭",
                            detail: "在设置里打开「此 Mac」或「NAS」")
        } else if model.scope == .nas, !model.hasSelectedNASSource {

            VStack(alignment: .leading, spacing: 0) {
                SearchStateView(symbol: "externaldrive", title: "NAS 搜索尚未就绪",
                                detail: model.nasSearchAvailabilityMessage)
                Button("打开搜索来源设置") { openSettings() }
                    .padding(.leading, Self.stateLeadingInset).padding(.bottom, 12)
            }
        } else if isBelowNASMinimum {

            SearchStateView(symbol: "text.cursor", title: "继续输入以搜索 NAS",
                            detail: "NAS 搜索至少需要 2 个字符。本机结果照常显示。")
        } else if model.searching || pending {

            SearchStateView(symbol: "magnifyingglass", title: "正在搜索", detail: "正在查找匹配的文件与文件夹", loading: true)
        } else if RemoteSearchPrompt.shouldShow(remoteSearchPending: model.remoteSearchPending,
                                                isSearching: model.searching || pending,
                                                hasFailure: model.searchFailure != nil,
                                                queryAcceptedForNAS: !isBelowNASMinimum) {
            VStack(alignment: .leading, spacing: 0) {
                SearchStateView(symbol: "return", title: RemoteSearchPrompt.emptyTitle,
                                detail: RemoteSearchPrompt.emptyDetail(
                                    nasScopeOnly: model.scope == .nas || model.tokenBar.location.sourceID != nil))
                Button(RemoteSearchPrompt.actionTitle) { model.changedQuery(remote: true, keepLocalResults: true) }
                    .padding(.leading, Self.stateLeadingInset).padding(.bottom, 12)
            }
        } else {

            let actions = SearchEmptyHint.actions(hasFileType: model.tokenBar.hasFileType,
                                                 hasLocation: model.tokenBar.hasLocation)
            VStack(alignment: .leading, spacing: 0) {
                SearchStateView(symbol: "doc.text.magnifyingglass",
                                title: SearchEmptyHint.title(query: model.effectiveTourQuery),
                                detail: SearchEmptyHint.detail(locationTitle: model.limitedLocationTitle))
                if !actions.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(actions) { action in
                            Button(action.title) { applyEmptyStateAction(action) }
                                .controlSize(.small)
                        }
                    }

                    .padding(.leading, Self.stateLeadingInset).padding(.bottom, 12)
                }
            }
        }
    }

    private static let stateLeadingInset: CGFloat = 53

    private func applyEmptyStateAction(_ action: SearchEmptyHint.Action) {
        switch action {
        case .clearFileType: model.tokenBar.clear(.fileType)
        case .widenLocation: model.tokenBar.clear(.location)
        }
        model.changedQuery(remote: true)
    }

    private var searchIsEnabled: Bool {
        (model.localEnabled && model.scope != .nas) || (model.enabled && model.scope != .local)
    }

    private var isBelowNASMinimum: Bool {
        !NASQueryPolicy.accepted(model.tokenBar.searchText(keyword: model.effectiveTourQuery))
    }

    private func applyPreviewSelectionIfRequested() {
        #if DEBUG
        guard AppEnvironment.isPreview, !previewSelectionApplied,
              let raw = ProcessInfo.processInfo.environment["FF_UI_SELECT"],
              let index = Int(raw), visibleResults.indices.contains(index) else { return }
        previewSelectionApplied = true
        model.selected = visibleResults[index].id
        #endif
    }

    private func startPreviewLensSweepIfRequested() {
        #if DEBUG
        guard AppEnvironment.isPreview,
              let raw = ProcessInfo.processInfo.environment["FF_UI_LENS_SWEEP"],
              let interval = Double(raw), interval > 0, !previewSweeping else { return }
        previewSweeping = true
        Task { @MainActor in
            var step = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(interval))
                let limit = min(visibleResults.count, SearchLayout.maximumVisibleRows)
                guard limit > 1 else { continue }
                step = (step + 1) % limit
                model.selected = visibleResults[step].id
            }
        }
        #endif
    }
}

private struct ScrollActivityObserver: NSViewRepresentable {
    let onChange: (Bool) -> Void

    final class Coordinator {
        var observer: NSObjectProtocol?
        var idle: DispatchWorkItem?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {

        DispatchQueue.main.async { [weak view] in
            guard let view, context.coordinator.observer == nil,
                  let scrollView = view.enclosingScrollView else { return }
            let coordinator = context.coordinator
            coordinator.observer = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification,
                object: scrollView.contentView, queue: .main) { _ in
                    MainActor.assumeIsolated {
                        onChange(true)
                        coordinator.idle?.cancel()
                        let idle = DispatchWorkItem { onChange(false) }
                        coordinator.idle = idle
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: idle)
                    }
                }
        }
    }
}
