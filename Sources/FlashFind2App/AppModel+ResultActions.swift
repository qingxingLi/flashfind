import AppKit
import SwiftUI
import Combine
import FlashFindCore

extension AppModel {
    func currentResult(_ result: SearchResult) -> SearchResult? {
        guard canUseDisplayedResults, results.contains(where: { $0.id == result.id }) else { return nil }
        return actionableRow(result)
    }

    func pinnedResult(_ result: SearchResult) -> SearchResult? { actionableRow(result) }

    private func actionableRow(_ row: SearchResult) -> SearchResult? {
        return row
    }

    func fileURL(_ result: SearchResult) async throws -> URL {
        if let local = result.localURL { return local }
        if let sourceID = result.sourceID,
           let provider = nativeProviders.values.first(where: { $0.source.id == sourceID }) {
            return try await provider.verifiedFileURL(result)
        }
        throw FlashFindError.message("此结果来自已下线的搜索来源，无法打开")
    }

    func preferredOpenTarget(_ result: SearchResult) async throws -> SearchOpenTarget {
        if let sourceID = result.sourceID,
           let provider = nativeProviders.values.first(where: { $0.source.id == sourceID }) {
            if provider.config.vendor == .fnos {
                return try await provider.verifiedOpenTarget(result)
            }
            if provider.config.vendor == .synology || provider.config.vendor == .openlist {
                return try await provider.preferredOpenTarget(result)
            }
        }
        if case .webURL = result.openTarget { return result.openTarget }
        return .mountedFile(try await fileURL(result))
    }

    func fileURLWithoutMounting(_ result: SearchResult) throws -> URL {
        if let local = result.localURL { return local }
        if let sourceID = result.sourceID,
           let provider = nativeProviders.values.first(where: { $0.source.id == sourceID }) {
            return try provider.verifiedFileURLWithoutMounting(result)
        }
        throw FlashFindError.message("此结果来自已下线的搜索来源，无法打开")
    }

    func openSelectedResult() { if let row = results.first(where: { $0.id == selected }) { openCurrentResult(row) } }
    var selectedResult: SearchResult? { results.first { $0.id == selected } }
    func revealSelectedResult() { if let row = selectedResult { openCurrentResult(row, reveal: true) } }
    func quickLookSelectedResult() { if let row = selectedResult { quickLook(row) } }
    func openCurrentResult(_ result: SearchResult, reveal: Bool = false) { open(result, reveal: reveal) }

    func quickLook(_ result: SearchResult) { resultActions.quickLook(result) }

    func downloadAndOpen(_ result: SearchResult) { resultActions.downloadAndOpen(result) }
    func downloadToFolder(_ result: SearchResult) { resultActions.downloadToFolder(result) }
    func copyName(_ result: SearchResult) { resultActions.copyName(result) }
    func open(_ result: SearchResult, reveal: Bool = false) {
        if canUseDisplayedResults { recordSearchHistory() }
        resultActions.open(result, reveal: reveal)
    }

    private var pinnedResolver: (SearchResult) -> SearchResult? {
        { [weak self] result in self?.pinnedResult(result) }
    }
    func openPinned(_ result: SearchResult, reveal: Bool = false) {
        resultActions.open(result, reveal: reveal, resolve: pinnedResolver)
    }
    func quickLookPinned(_ result: SearchResult) { resultActions.quickLook(result, resolve: pinnedResolver) }
    func copyPinned(_ result: SearchResult) { resultActions.copyPath(result, resolve: pinnedResolver) }
    func copyPinnedWebLink(_ result: SearchResult) { resultActions.copyWebLink(result, resolve: pinnedResolver) }
    func connectInFinder(_ smbURL: String) { resultActions.connectInFinder(smbURL) }
    func retryOpenCurrentResult() { resultActions.retryOpen(selectedResult) }
    func copy(_ result: SearchResult) { resultActions.copyPath(result) }
    func copyWebLink(_ result: SearchResult) { resultActions.copyWebLink(result) }
}
