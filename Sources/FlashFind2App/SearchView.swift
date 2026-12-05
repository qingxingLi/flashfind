import SwiftUI
import FlashFindCore

struct SearchView: View {
    @ObservedObject var model: AppModel
    @State private var settingsPage: SettingsPane = .search
    @State private var configuredPreviewSettings = false
    @State private var hintDismissTask: Task<Void, Never>?
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var glassStyle: SearchGlassStyle {
        #if DEBUG
        if AppEnvironment.isPreview,
           ProcessInfo.processInfo.environment["FF_UI_SEARCH_LEGACY"] == "1" { return .legacy }
        #endif
        return SearchGlass.style(reduceTransparency: reduceTransparency)
    }


    private var hasQuery: Bool { !model.effectiveTourQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var showsHint: Bool { !hasQuery && model.searchHintsVisible }


    private var hintHeight: CGFloat { 38 }

    private var fieldModuleHeight: CGFloat {
        SearchFieldModule.height(showsHint: showsHint, hintHeight: hintHeight)
    }


    private var fieldModule: some View {
        SearchFieldModule(query: Binding(
            get: { model.effectiveTourQuery },
            set: { newValue in
                guard !TourRunner.shared.running else { return }
                if model.tourDemoActive {
                    model.tourDemoQuery = newValue
                    model.changedQuery()
                } else {
                    model.query = newValue
                }
            }), focused: $focused,
                          searching: model.searching || pending,
                          submit: model.submitFromField,
                          research: { model.changedQuery(remote: true) },
                          openSettings: openSettings,
                          showsHint: showsHint,
                          hintLines: SearchHintGuide.lines,
                          hintHeight: hintHeight,
                          style: glassStyle,
                          history: model.searchHistory.queries,
                          applyHistory: { model.applySearchHistory($0) },
                          removeHistory: { model.removeSearchHistoryItem($0) },
                          clearHistory: { model.clearSearchHistory() })
    }

    private var pending: Bool {
        hasQuery && !model.canUseDisplayedResults && model.searchFailure == nil
    }

    var body: some View {
        fieldModule
            .frame(maxWidth: .infinity)
            .frame(height: fieldModuleHeight)
            .background(SearchPanelSizing(height: fieldModuleHeight, animate: !reduceMotion).frame(width: 0, height: 0))
            .background(keyboardScope)
            .onChange(of: model.query) { _ in model.changedQuery() }
            .onChange(of: model.scope) { _ in model.changedQuery() }
            .onChange(of: model.searchHintsVisible) { visible in
                hintDismissTask?.cancel()
                guard visible else { return }
                hintDismissTask = Task {
                    try? await Task.sleep(for: .seconds(8))
                    guard !Task.isCancelled else { return }
                    model.dismissSearchHints()
                }
            }
            .onAppear {
                model.showSearch()
                focused = !TourRunner.shared.running
                applyPreviewHooks()
            }
            .onExitCommand { if !TourRunner.shared.running { model.hideSearch() } }
            .onReceive(NotificationCenter.default.publisher(for: .showFlashFind2)) { _ in
                focused = !TourRunner.shared.running
            }
            .onReceive(NotificationCenter.default.publisher(for: .focusFlashFindField)) { _ in
                focused = !TourRunner.shared.running
            }
            .onReceive(NotificationCenter.default.publisher(for: .openFlashFindSettings)) { _ in
                openSettings()
            }
            .onReceive(NotificationCenter.default.publisher(for: .closePreviewSettings)) { _ in
                if AppEnvironment.isPreview { SettingsWindow.shared.close() }
            }
    }

    private var keyboardScope: some View {
        SearchKeyboardScope(enabled: true,
                            accepts: { SearchWindowRegistry.shared.contains($0) },
                            searchFocused: focused,
                            query: model.effectiveTourQuery,
                            hasSelectableResult: model.canUseDisplayedResults && !model.results.isEmpty,
                            resultsActive: resultsActive,
                            move: model.moveResultSelection,
                            submit: { model.dismissSearchHints(); model.submitFromField() },
                            reveal: { model.dismissSearchHints(); model.revealSelectedResult() },
                            quickLook: { model.dismissSearchHints(); model.quickLookSelectedResult() },
                            copyPath: { if let row = model.selectedResult { model.copy(row) } },
                            hide: model.hideSearch,
                            hasSearchToken: model.hasSearchToken,
                            keywordEmpty: model.keywordIsEmpty,
                            deleteSearchToken: { model.deleteSearchToken() })
            .frame(width: 0, height: 0)
    }

    private var resultsActive: Bool {
        let focusIsElsewhere = !focused || model.resultsWindowIsKey
        return focusIsElsewhere && model.canUseDisplayedResults && !model.results.isEmpty
    }

    private func openSettings() {
        settingsPage = Self.previewSettingsPage ?? .search
        NSApp.activate(ignoringOtherApps: true)
        SettingsWindow.shared.show(model: model, page: settingsPage)
    }


    private func applyPreviewHooks() {
        #if DEBUG
        if AppEnvironment.isPreview,
           ProcessInfo.processInfo.environment["FF_UI_HINTS"] == "1" {
            model.searchHintsVisible = true
        }
        if AppEnvironment.isPreview {
            model.loadPreviewSavedSourcesIfRequested()
        }
        if AppEnvironment.isPreview,
           let raw = ProcessInfo.processInfo.environment["FF_UI_TYPE"],
           let index = Int(raw),
           SearchTypeBar.entries.indices.contains(index) {
            if let type = SearchTypeBar.entries[index].fileType {
                model.tokenBar.setFileType(type)
            } else {
                model.tokenBar.clear(.fileType)
            }
        }
        if AppEnvironment.isPreview,
           let raw = ProcessInfo.processInfo.environment["FF_UI_SIDEBAR"],
           let index = Int(raw) {
            let entries = model.sidebarEntries
            if entries.indices.contains(index) {
                model.tokenBar.setLocation(entries[index].target)
            }
        }
        model.applyPreviewEmptyResultsIfRequested()
        model.applyPreviewTruncatedResultsIfRequested()
        model.applyPreviewDemoResultsIfRequested()
        if AppEnvironment.isPreview,
           ProcessInfo.processInfo.environment["FF_UI_PIN"] == "1" {
            let secondQuery = ProcessInfo.processInfo.environment["FF_UI_DEMO_SECOND"]
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                if secondQuery != nil { model.trimPreviewDemoResultsForPinningIfRequested() }
                model.pinCurrentResults()
            }
            if let secondQuery, !secondQuery.isEmpty {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                    model.applyPreviewDemoSecondQueryIfRequested()
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                    model.applyPreviewDemoSecondResultsOnly()
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.9) {
                    PinnedResultsWindows.shared.demoMovePanelsAboveField()
                }
            }
        }
        #endif
        if AppEnvironment.isPreview, ProcessInfo.processInfo.environment["FF_UI_SETTINGS"] == "1", !configuredPreviewSettings {
            configuredPreviewSettings = true
            model.loadPreviewSavedSourcesIfRequested()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { openSettings() }
        }
    }

    private static var previewSettingsPage: SettingsPane? {
        #if DEBUG
        guard AppEnvironment.isPreview,
              let raw = ProcessInfo.processInfo.environment["FF_UI_SETTINGS_PAGE"] else { return nil }
        return SettingsPane(rawValue: raw)
        #else
        return nil
        #endif
    }
}
