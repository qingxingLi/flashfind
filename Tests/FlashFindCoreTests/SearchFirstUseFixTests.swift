import XCTest
@testable import FlashFindCore

// MARK: - 第 1 项：SearchCompletionTracker 对称过滤

final class SearchCompletionTrackerDispatchTests: XCTestCase {
    private let planned: Set<String> = ["local_mac", "local_apps", "nas-1"]
    private let nasIDs: Set<String> = ["nas-1"]

    func testTypingKeepsNASWhenAutoSearchEnabled() {
        let got = SearchCompletionTracker.dispatchedSources(
            planned: planned, remoteSourceIDs: nasIDs, includeLocal: true, includeRemote: false)
        XCTAssertEqual(got, planned)
    }

    func testTypingDropsNASWhenAutoSearchDisabled() {
        let got = SearchCompletionTracker.dispatchedSources(
            planned: planned, remoteSourceIDs: nasIDs, includeLocal: true, includeRemote: false,
            remoteSearchesWhileTyping: false)
        XCTAssertEqual(got, ["local_mac", "local_apps"])
    }

    func testOneCharacterDropsNAS() {
        let got = SearchCompletionTracker.dispatchedSources(
            planned: planned, remoteSourceIDs: nasIDs, includeLocal: true, includeRemote: false,
            queryAcceptedForNAS: false)
        XCTAssertEqual(got, ["local_mac", "local_apps"])
    }

    func testReturnKeepsEverySource() {
        let got = SearchCompletionTracker.dispatchedSources(
            planned: planned, remoteSourceIDs: nasIDs, includeLocal: true, includeRemote: true)
        XCTAssertEqual(got, planned)
    }

    func testNASSupplementKeepsOnlyNAS() {
        let got = SearchCompletionTracker.dispatchedSources(
            planned: planned, remoteSourceIDs: nasIDs, includeLocal: false, includeRemote: true)
        XCTAssertEqual(got, ["nas-1"])
    }

    func testEmptyPlannedStaysEmpty() {
        let got = SearchCompletionTracker.dispatchedSources(
            planned: [], remoteSourceIDs: nasIDs, includeLocal: true, includeRemote: true)
        XCTAssertTrue(got.isEmpty)
    }
}

// MARK: - 第 2 项：按 Return 搜索 NAS 提示判定

final class RemoteSearchPromptTests: XCTestCase {
    func testNeedsAllFourConditions() {
        XCTAssertTrue(RemoteSearchPrompt.shouldShow(remoteSearchPending: true, isSearching: false,
                                                    hasFailure: false, queryAcceptedForNAS: true))
        XCTAssertFalse(RemoteSearchPrompt.shouldShow(remoteSearchPending: false, isSearching: false,
                                                     hasFailure: false, queryAcceptedForNAS: true))
        XCTAssertFalse(RemoteSearchPrompt.shouldShow(remoteSearchPending: true, isSearching: true,
                                                     hasFailure: false, queryAcceptedForNAS: true))
        XCTAssertFalse(RemoteSearchPrompt.shouldShow(remoteSearchPending: true, isSearching: false,
                                                     hasFailure: true, queryAcceptedForNAS: true))
        XCTAssertFalse(RemoteSearchPrompt.shouldShow(remoteSearchPending: true, isSearching: false,
                                                     hasFailure: false, queryAcceptedForNAS: false))
    }

    func testCopyIsCentralized() {
        XCTAssertEqual(RemoteSearchPrompt.emptyTitle, "按 Return 搜索 NAS")
        XCTAssertEqual(RemoteSearchPrompt.actionTitle, "立即搜索 NAS")
        XCTAssertTrue(RemoteSearchPrompt.emptyDetail(nasScopeOnly: false).contains("本机未找到匹配项"))
        XCTAssertFalse(RemoteSearchPrompt.emptyDetail(nasScopeOnly: true).contains("本机未找到匹配项"))
    }
}

// MARK: - 第 3 项：searchDebounced 真防抖

@MainActor private final class CountingProvider: SearchProvider {
    let source = SearchSource.local
    private(set) var submitted: [String] = []
    func cancel(queryID: UUID) {}
    func search(_ text: String, queryID: UUID, emit: @escaping @MainActor (ProviderEvent) -> Void) async {
        submitted.append(text)
        emit(ProviderEvent(queryID: queryID, sourceID: source.id, results: [], state: .completed))
    }
}

@MainActor private func waitUntil(_ timeout: Double = 2, _ condition: () -> Bool) async {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 5_000_000) }
}

final class SearchDebounceTests: XCTestCase {
    @MainActor func testTypingBurstCoalescesToLastQuery() async {
        let provider = CountingProvider()
        let coordinator = SearchCoordinator(providers: [provider])
        coordinator.localDebounceNanoseconds = 60_000_000
        for text in ["o", "od", "odoo"] {
            coordinator.searchDebounced(text, rootLimit: nil, includeRemote: false, queryID: UUID()) { _ in }
        }
        await waitUntil { !provider.submitted.isEmpty }
        XCTAssertEqual(provider.submitted, ["odoo"], "连打期间只应提交最后一个词")
    }

    @MainActor func testReturnSkipsDebounce() async {
        let provider = CountingProvider()
        let coordinator = SearchCoordinator(providers: [provider])
        coordinator.localDebounceNanoseconds = 5_000_000_000
        let started = DispatchTime.now().uptimeNanoseconds
        coordinator.searchDebounced("odoo", rootLimit: nil, includeRemote: true, queryID: UUID()) { _ in }
        await waitUntil { !provider.submitted.isEmpty }
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000
        XCTAssertLessThan(elapsed, 400, "回车分支不得进入防抖")
    }
}

// MARK: - 第 4 项：Spotlight 取消竞态

private final class ContinuationBox: @unchecked Sendable {
    var release: CheckedContinuation<Void, Never>?
}

final class SpotlightCancellationTests: XCTestCase {
    @MainActor func testCancelDuringInspectStopsSearchWithoutStartingQuery() async throws {
        let provider = SpotlightProvider()
        let inspectEntered = expectation(description: "inspect entered")
        let box = ContinuationBox()
        provider.inspectAvailability = {
            inspectEntered.fulfill()
            await withCheckedContinuation { box.release = $0 }
            return SpotlightAvailability(state: .available, message: "ok")
        }

        let task = Task<[SearchResult], Error> { try await provider.search("报告") }
        await fulfillment(of: [inspectEntered], timeout: 2)
        provider.cancel()
        box.release?.resume()

        do {
            _ = try await task.value
            XCTFail("取消后应当抛 CancellationError")
        } catch is CancellationError {
            // expected
        }
    }
}

// MARK: - 第 5 项： NASAutoConnectRunner 默认退避

final class NASAutoConnectBackoffTests: XCTestCase {
    @MainActor func testDefaultSleepActuallyWaits() async {
        let runner = NASAutoConnectRunner()
        let started = DispatchTime.now().uptimeNanoseconds
        await runner.sleep(0.08)
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000
        XCTAssertGreaterThan(elapsed, 40, "默认 sleep 必须是真实等待，不能是空实现")
    }

    @MainActor func testDefaultSleepIsCancellable() async {
        let runner = NASAutoConnectRunner()
        let task = Task { await runner.sleep(30) }
        task.cancel()
        let started = DispatchTime.now().uptimeNanoseconds
        await task.value
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000
        XCTAssertLessThan(elapsed, 500, "取消后默认 sleep 必须立即返回")
    }
}

// MARK: - 第 6 项：shouldKeepLocalResults 纯函数

final class RemoteSearchPromptKeepLocalTests: XCTestCase {
    func testKeepsLocalOnlyWhenAlreadyCurrentAndNotSearching() {
        XCTAssertTrue(RemoteSearchPrompt.shouldKeepLocalResults(localResultsCurrent: true, isSearching: false))
        XCTAssertFalse(RemoteSearchPrompt.shouldKeepLocalResults(localResultsCurrent: false, isSearching: false))
        XCTAssertFalse(RemoteSearchPrompt.shouldKeepLocalResults(localResultsCurrent: true, isSearching: true))
        XCTAssertFalse(RemoteSearchPrompt.shouldKeepLocalResults(localResultsCurrent: false, isSearching: true))
    }
}

// MARK: - 第 7 项：SpotlightAvailability.inspect 真取消

final class SpotlightAvailabilityCancellationTests: XCTestCase {
    func testCancelReturnsPromptlyWithoutWaitingForMdutilBudget() async {
        let task = Task { await SpotlightAvailability.inspect() }
        await Task.yield()
        task.cancel()
        let started = DispatchTime.now().uptimeNanoseconds
        let result = await task.value
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000
        XCTAssertLessThan(elapsed, 500, "取消后 inspect 必须立即返回，不能等满 mdutil 的 2 秒预算")
        XCTAssertEqual(result.state, .unavailable)
    }
}

// MARK: - 第 8 项：App 层接线结构测试（锁死 3 处边界补改）

final class FirstUseFixAppWiringTests: XCTestCase {
    private func appCode() throws -> String {
        try AppModelSource.read(callerFilePath: #filePath)
    }

    private func resultsModuleCode() throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent("Sources/FlashFind2App/SearchResultsModule.swift")
        let source = try String(contentsOf: url, encoding: .utf8)
        return source.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
    }

    func testBoundaryFixesAreWired() throws {
        let code = try appCode()
        XCTAssertTrue(code.contains("SearchCompletionTracker.dispatchedSources("),
                      "requested 必须走 Core 的对称过滤纯函数")
        XCTAssertTrue(code.contains("if requested.isEmpty { publishCurrent(text, searchScope, revision); return }"),
                      "无派发来源时必须立即提交并返回，封死假转圈")
        XCTAssertTrue(code.contains("NASQueryPolicy.accepted(searchText)"),
                      "remoteSearchPending 必须校验搜索词达到 NAS 最小长度")
        XCTAssertTrue(code.contains("!SearchCoordinator.remoteSearchesWhileTyping"),
                      "打字自动搜 NAS 后不再弹「按 Return 搜 NAS」提示")
        XCTAssertTrue(code.contains("queryAcceptedForNAS: NASQueryPolicy.accepted(searchText)"),
                      "1 字符不派发 NAS")
        XCTAssertTrue(code.contains("changedQuery(remote: true, keepLocalResults: false)"),
                      "回车零防抖立刻搜本机 + NAS")
        XCTAssertTrue(code.contains("@Published var remoteSearchPending"),
                      "remoteSearchPending 必须可驱动界面刷新")
        XCTAssertTrue(code.contains("let immediate = remote || nextQueryChangeIsImmediate"),
                      "历史项改成非防抖搜索时不能被 SwiftUI onChange 二次触发取消")

        let module = try resultsModuleCode()
        let showCount = module.components(separatedBy: "RemoteSearchPrompt.shouldShow(").count - 1
        XCTAssertGreaterThanOrEqual(showCount, 2,
                                    "状态栏与空态两处都必须走 RemoteSearchPrompt.shouldShow 单一出处")
        guard let emptyStateRange = module.range(of: "private var emptyState") else {
            XCTFail("找不到 emptyState"); return
        }
        let emptyState = String(module[emptyStateRange.lowerBound...])
        guard let searching = emptyState.range(of: "model.searching || pending"),
              let shouldShow = emptyState.range(of: "RemoteSearchPrompt.shouldShow(") else {
            XCTFail("emptyState 缺少 searching 或 shouldShow 接线"); return
        }
        XCTAssertLessThan(searching.lowerBound, shouldShow.lowerBound,
                          "搜索中分支必须排在 NAS 提示之前，避免打字首帧闪现提示")
        XCTAssertTrue(module.contains("tokenBar.searchText(keyword:"),
                      "isBelowNASMinimum 必须与 AppModel 同源校验 searchText")
        XCTAssertTrue(module.contains("model.changedQuery(remote: true)"),
                      "点换回全部位置 / 不限类型要立刻全量重搜")
    }
}
