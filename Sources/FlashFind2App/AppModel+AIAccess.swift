import Foundation
import FlashFindCore

struct AIAccessCandidate: Identifiable, Hashable {
    let id: String
    let name: String
}

extension AppModel {

    var aiAccessCandidates: [AIAccessCandidate] {
        [AIAccessCandidate(id: SearchSource.local.id, name: SearchSource.local.displayName)]
            + nasSources.map { AIAccessCandidate(id: $0.sourceID, name: $0.displayName) }
    }

    var aiAccessExistingSourceIDs: Set<String> {
        Set(aiAccessCandidates.map(\.id))
    }

    var aiAccessUsableCandidates: [AIAccessCandidate] {
        aiAccessCandidates.filter { candidate in
            candidate.id != SearchSource.local.id || localEnabled
        }
    }

    var aiAccessProviders: [String: any SearchProvider] {

        applyLocalScopeToProvider()
        var map: [String: any SearchProvider] = [localProvider.source.id: localProvider]
        for provider in nativeProviders.values {
            map[provider.source.id] = provider
        }
        return map
    }

    func applyLocalScopeToProvider() {

        let scope = LocalSearchScope.assemble(folders: localFolders, mode: localSearchMode,
                                              includeContent: includeContentSearch)
        localProvider.folders = scope.folders
        localProvider.mode = scope.mode
        localProvider.includeContent = scope.includeContent
    }

    func aiAccessScheduler() -> SearchScheduler? {
        ensureProviderCoordinator()
        return providerCoordinator?.searchScheduler
    }

    var mcpHelperStatus: MCPHelperStatus {
        mcpAuthority?.helperStatus ?? .notStarted
    }

    var aiHistorySummary: AIHistorySummary {
        AIHistorySummary(isRecording: aiAccess.saved.isEnabled,
                         eventCount: mcpAuthority?.historyEventCount() ?? nil)
    }

    func clearAIHistory() -> AIHistoryClearOutcome {
        mcpAuthority?.clearHistory() ?? .unavailable
    }

    var isAIAccessGranted: Bool { aiAccess.saved.isEnabled }

    var aiIntegrationPrompt: MCPIntegrationPrompt {
        MCPIntegrationPrompt(
            helperPath: MCPIntegrationPrompt.helperPath(forAppAt: Bundle.main.bundleURL))
    }
}
