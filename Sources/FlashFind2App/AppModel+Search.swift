import AppKit
import SwiftUI
import Combine
import FlashFindCore

extension AppModel {

    func showSearchHintsIfNeeded() {
        guard !AppEnvironment.isPreview, SearchHintGuide.shouldShow(preferences: preferences) else { return }
        guard query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        searchHintsVisible = true
    }

    func dismissSearchHints() {
        guard searchHintsVisible else { return }
        searchHintsVisible = false
        SearchHintGuide.markShown(preferences: preferences)
    }

    func showSearch() {
        defer { hiddenAt = nil }
        guard SearchSessionMemory.shouldRestore(hiddenAt: hiddenAt,
                                               hasQuery: !displayedQuery.isEmpty,
                                               resultsAreValid: canUseDisplayedResults) else {
            if hiddenAt != nil { clearSearchSession() }
            return
        }
        query = displayedQuery
    }

    func clearSearchSession() {
        query = ""
        clearResults()
        selected = nil
        searchFailure = nil
        searchWarnings = []
        resultsAreCurrent = false
        displayedQuery = ""
        remoteSearchPending = false
        changedQuery()
    }

    func hideSearch() {
        hiddenAt = Date()
        hidePanel?()
        NotificationCenter.default.post(name: .flashFindPanelHidden, object: nil)
    }

    func integrateResults(_ incoming: [SearchResult]) {
        guard !incoming.isEmpty else { return }
        resultWindow.integrate(incoming)
        results = resultWindow.rows
        matchedResultCount = resultWindow.totalMatched
    }

    var canShowMoreResults: Bool { canUseDisplayedResults && resultWindow.canShowMore }

    func showMoreResults() {
        guard resultWindow.showMore() else { return }
        results = resultWindow.rows
    }

    func currentPinnedResults() -> PinnedResults? {
        guard canUseDisplayedResults, !results.isEmpty else { return nil }
        return PinnedResults(query: effectiveTourQuery,
                             rows: results,
                             totalMatched: matchedResultCount,
                             locationTitle: limitedLocationTitle,
                             fileType: tokenBar.fileType,
                             location: tokenBar.location)
    }

    func pinCurrentResults() {
        guard let snapshot = currentPinnedResults() else { return }
        commitFieldPosition?()
        let anchor = SearchWindowRegistry.shared.fieldFrame
        guard PinnedResultsWindows.shared.present(snapshot, model: self, near: anchor) != nil else { return }
        if !tourDemoActive { clearSearchSession() }
        NotificationCenter.default.post(name: .focusFlashFindField, object: nil)
    }

    func clearResults() {
        resultWindow.reset()
        results = []
        matchedResultCount = 0
    }

    func setFixtureResults(_ rows: [SearchResult]) {
        resultWindow = .fixture(rows)
        results = resultWindow.rows
        matchedResultCount = resultWindow.totalMatched
    }

    func invalidate() {        providerCoordinator?.cancel()
        contextRevision &+= 1; resultsAreCurrent = false; displayedRevision = nil
        searchTask?.cancel(); spotlight?.cancel(); queryID = UUID()
        clearResults(); selected = nil; searching = false; remoteSearchPending = false
    }

    func submitFromField() {
        if selected == nil && searching {
            changedQuery(remote: true, keepLocalResults: false)
            return
        }
        openSelectedResult()
    }

    func changedQuery(remote: Bool = false, keepLocalResults: Bool = false) {
        let immediate = remote || nextQueryChangeIsImmediate
        nextQueryChangeIsImmediate = false
        dismissSearchHints()
        searchTask?.cancel(); spotlight?.cancel(); let id = UUID(); queryID = id
        resultsAreCurrent = false; displayedRevision = nil; searchFailure = nil; searchWarnings = []
        openFailure = nil
        let text = effectiveTourQuery, revision = contextRevision, searchScope = scope
        let searchText = tokenBar.searchText(keyword: text)
        if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            clearResults(); selected = nil; searching = false; remoteSearchPending = false; return
        }
        if tourDemoActive {
            let family = SearchQueryParser.parse(tokenBar.fileType?.formatWord ?? "").extensions
            setFixtureResults(TourDemo.results(matching: searchText,
                                              fileType: family.isEmpty ? nil : TourDemoFileType(extensions: family)))
            selected = results.first?.id
            publishCurrent(text, searchScope, revision)
            searching = false
            return
        }
        if AppEnvironment.isPreview {
            setFixtureResults(AppEnvironment.fixtures(for: query))
            selected = results.first?.id
            publishCurrent(text, searchScope, revision); searching = false
            if query == "error" { searchFailure = "NAS 暂时不可用，请检查网络连接。" }
            return
        }
        ensureProviderCoordinator();providerCoordinator?.cancel()
        if !keepLocalResults { clearResults();selected=nil }
        applyLocalScopeToProvider()
        for provider in nativeProviders.values { provider.queryBudgetMs = max(1, min(120, nativeSearchTimeoutSeconds)) * 1000 }
        let inputs = SearchRequestInputs.assemble(
            localEnabled: localEnabled,
            masterEnabled: enabled,
            scopeIncludesLocal: scope != .nas,
            scopeIncludesNAS: scope != .local,
            providers: nativeProviders.map { (id: $0.key, ready: $0.value.ready) },
            configs: nasSources.map { (id: $0.id, sourceID: $0.sourceID, enabled: $0.enabled, scopes: $0.scopes) },
            target: tokenBar.location)
        let plan = SearchRequestPlan(
            localSourceID: SearchSource.local.id,
            appSourceID: SearchSource.apps.id,
            includeLocal: inputs.includeLocal,
            includeApps: inputs.includeApps,
            includeNAS: inputs.includeNAS,
            nasCandidates: inputs.nasCandidates,
            target: inputs.target,
            authorizedRoots: inputs.authorizedRoots)
        let rootLimit = plan.rootLimit
        let requestedAll = plan.sourceIDs
        let nasIDs = Set(nativeProviders.values.filter { $0.source.type == .nas }.map(\.source.id))
        remoteSearchPending = !immediate && !requestedAll.isDisjoint(with: nasIDs)
            && NASQueryPolicy.accepted(searchText) && !SearchCoordinator.remoteSearchesWhileTyping
        let requested = SearchCompletionTracker.dispatchedSources(
            planned: requestedAll, remoteSourceIDs: nasIDs,
            includeLocal: !keepLocalResults, includeRemote: immediate,
            queryAcceptedForNAS: NASQueryPolicy.accepted(searchText))
        var completion = SearchCompletionTracker(requested: requested)
        searchTask=Task { [weak self] in
            guard let self else { return }
            guard queryID==id,contextRevision==revision else { return }
            searching = !requested.isEmpty
            // 没有任何来源被派发（仅搜 NAS 打字 / NAS 断开后再按 Return）：
            // 立即标记为已呈现并返回，封死 pending 永久为 true 的假转圈。
            if requested.isEmpty { publishCurrent(text, searchScope, revision); return }
            providerCoordinator?.searchDebounced(searchText,sources:requested,rootLimit:rootLimit,
                                                 includeRemote: immediate,includeLocal: !keepLocalResults,
                                                 queryID:id) { [weak self] event in
                guard let self,self.queryID==id,self.contextRevision==revision else { return }
                self.recordProviderEvent(event)
                if !event.results.isEmpty {
                    integrateResults(event.results)
                }
                if !self.results.contains(where:{$0.id==self.selected}) { self.selected=self.results.first?.id }
                completion.note(event)
                if let message=event.message,!self.searchWarnings.contains(message) { self.searchWarnings.append(message) }
                self.searching = completion.isSearching
                self.searchFailure=nil
                self.publishCurrent(text,searchScope,revision)
            }
        }
    }
    func publishCurrent(_ text: String, _ searchScope: SearchScope, _ revision: UInt64) {
        displayedQuery = text; displayedScope = searchScope; displayedRevision = revision
        displayedTokenBar = tokenBar; resultsAreCurrent = true
    }
    func moveResultSelection(_ delta: Int) {
        guard canUseDisplayedResults, !results.isEmpty else { return }
        let current = results.firstIndex(where: { $0.id == selected }) ?? (delta > 0 ? -1 : results.count)
        selected = results[max(0, min(results.count - 1, current + delta))].id
    }
    func ensureNASSearchEnabled() {
        guard NASMasterSwitchDecision.shouldAutoEnable(
                  enabled: enabled,
                  explicit: masterSwitchIsExplicit,
                  allowsAutomaticChange: !AppEnvironment.isPreview || fixtureMode) else { return }
        enabled = true
        masterSwitchIsExplicit = true
        preferences.set(true, forKey: NASMasterSwitch.storageKey)
        invalidate()
        changedQuery(remote: true)
    }

    func toggleNetwork() {
        guard !AppEnvironment.isPreview || fixtureMode else { return }
        masterSwitchIsExplicit = true
        preferences.set(enabled, forKey: NASMasterSwitch.storageKey)
        if enabled && !hasSelectedNASSource { status = nasSearchAvailabilityMessage }
        invalidate(); changedQuery(remote: true)
    }

    var commandSources: [SearchCommandCatalog.SourceEntry] {
        nasSources.filter(\.enabled).map { config in
            SearchCommandCatalog.SourceEntry(
                sourceID: config.sourceID,
                displayName: config.displayName,
                roots: config.scopes,
                ready: OfflineLocationDecision.readyForCommandSource(
                    configID: config.id,
                    readyByConfigID: nativeProviders.mapValues { $0.ready },
                    demoSourcesActive: AppEnvironment.demoSourcesActive))
        }
    }

    func isSourceReady(_ sourceID: String) -> Bool {
        OfflineLocationDecision.isSourceReady(
            sourceID: sourceID,
            configs: nasSources.map { (id: $0.id, sourceID: $0.sourceID) },
            readyByConfigID: nativeProviders.mapValues { $0.ready })
    }

    func commandItems(for kind: SearchCommandKind) -> [SearchCommandItem] {
        let natural = SearchCommandCatalog.items(kind: kind,
                                                 sources: commandSources,
                                                 includeLocal: localEnabled)
        return SearchCommandArrangement.arrange(natural,
                                                order: quickPick.order(for: kind),
                                                hidden: quickPick.hiddenIDs(for: kind))
    }

    var locationLabel: String? { SearchTargetLabel.label(for: tokenBar.location) }

    var hasSearchToken: Bool { !tokenBar.isEmpty }

    var keywordIsEmpty: Bool { effectiveTourQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    func applySearchTarget(_ target: SearchTarget) {
        tokenBar.setLocation(target)
        changedQuery(remote: true)
        if OfflineLocationDecision.shouldConnectNow(
            targetSourceID: target.sourceID,
            configs: nasSources.map { (id: $0.id, sourceID: $0.sourceID) },
            readyByConfigID: nativeProviders.mapValues { $0.ready }),
           let sourceID = target.sourceID {
            connectSourceForSearch(sourceID)
        }
    }

    private func connectSourceForSearch(_ sourceID: String) {
        guard let config = nasSources.first(where: { $0.sourceID == sourceID }),
              config.enabled else { return }
        let started = reconnectUsingStoredCredential(
            config.id,
            interactiveOTP: OfflineLocationDecision.shouldPromptOTPInteractively(isUserInitiated: true))
        searchWarnings.append(OfflineLocationDecision.connectionWarning(connectStarted: started,
                                                                          displayName: config.displayName))
    }

    func applyFileType(_ type: SearchFileTypeCatalog.FileType) {
        tokenBar.setFileType(type)
        changedQuery(remote: true)
    }

    var sidebarEntries: [SearchSidebar.Entry] {
        tourDemoActive ? tourSidebarEntries : SearchSidebar.entries(from: commandItems(for: .location))
    }

    var sidebarSelectionID: String? {
        SearchSidebar.selectedID(for: tokenBar.location, in: sidebarEntries)
    }

    var limitedLocationTitle: String? {
        SearchSidebar.limitedLocationTitle(for: tokenBar.location, in: sidebarEntries)
    }

    func selectSidebarEntry(at index: Int) {
        let entries = sidebarEntries
        guard entries.indices.contains(index) else { return }
        guard entries[index].id != sidebarSelectionID else { return }
        applySearchTarget(entries[index].target)
    }

    var typeBarSelectionID: String { SearchTypeBar.selectedID(for: tokenBar.fileType) }

    func selectTypeBarSegment(_ id: String) {
        guard id != typeBarSelectionID else { return }
        if let type = SearchTypeBar.fileType(for: id) {
            applyFileType(type)
        } else {
            clearFileType()
        }
    }

    func clearFileType() {
        guard tokenBar.hasFileType else { return }
        tokenBar.clear(.fileType)
        changedQuery(remote: true)
    }

    func deleteSearchToken() {
        guard let slot = tokenBar.slotToRemoveOnBackspace(keywordEmpty: keywordIsEmpty) else { return }
        tokenBar.clear(slot)
        changedQuery(remote: true)
    }

    private var historyWritable: Bool { !AppEnvironment.isPreview || fixtureMode }

    private func updateSearchHistory(_ transform: (SearchHistory) -> SearchHistory) {
        guard historyWritable else { return }
        let next = transform(searchHistory)
        guard next != searchHistory else { return }
        searchHistory = next
        next.save(to: preferences)
    }

    func recordSearchHistory() {
        updateSearchHistory { $0.recording(query) }
    }

    func applySearchHistory(_ text: String) {
        guard historyWritable else { return }
        if query == text {
            changedQuery(remote: true)
        } else {
            nextQueryChangeIsImmediate = true
            query = text
        }
        NotificationCenter.default.post(name: .focusFlashFindField, object: nil)
    }

    func removeSearchHistoryItem(_ text: String) {
        updateSearchHistory { $0.removing(text) }
    }

    func clearSearchHistory() {
        updateSearchHistory { $0.cleared() }
    }

    func setIncludeContentSearch(_ value: Bool) {
        guard historyWritable else { status = "UI 预览不修改真实设置"; return }
        guard value != includeContentSearch else { return }
        includeContentSearch = value
        preferences.set(value, forKey: ContentSearchPreference.storageKey)
        applyLocalScopeToProvider()
        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { changedQuery(remote: true) }
    }
}
