import XCTest
@testable import FlashFindCore

private let nasA = SearchSource(id: "nas-a", name: "NAS A", type: .nas, displayName: "NAS A")
private let nasB = SearchSource(id: "nas-b", name: "NAS B", type: .nas, displayName: "NAS B")

@MainActor
private final class ManualProvider: SearchProvider {
    let source: SearchSource
    private(set) var calls: [(queryID: UUID, owner: SearchOwner)] = []
    private(set) var cancelled: [UUID] = []
    private(set) var finished: [UUID] = []
    private var pending: [UUID: CheckedContinuation<Void, Never>] = [:]
    private var cancelledSet = Set<UUID>()

    var cancelDefersReturn = false

    init(_ source: SearchSource) { self.source = source }

    func search(_ text: String, queryID: UUID, emit: @escaping @MainActor (ProviderEvent) -> Void) async {
        await search(text, queryID: queryID, owner: .ui, emit: emit)
    }

    func search(_ text: String, queryID: UUID, owner: SearchOwner,
                emit: @escaping @MainActor (ProviderEvent) -> Void) async {
        calls.append((queryID, owner))
        await withCheckedContinuation { pending[queryID] = $0 }
        finished.append(queryID)
        let wasCancelled = cancelledSet.contains(queryID)
        emit(ProviderEvent(queryID: queryID, sourceID: source.id,
                           state: wasCancelled ? .cancelled : .completed))
    }

    func cancel(queryID: UUID) {
        cancelled.append(queryID)
        cancelledSet.insert(queryID)
        guard !cancelDefersReturn else { return }

        pending.removeValue(forKey: queryID)?.resume()
    }

    func release(_ queryID: UUID) {
        pending.removeValue(forKey: queryID)?.resume()
    }

    func started(_ queryID: UUID) -> Bool { calls.contains { $0.queryID == queryID } }
}

@MainActor
private final class TestClock {
    var now = Date(timeIntervalSince1970: 1_000_000)
    func advance(_ seconds: TimeInterval) { now = now.addingTimeInterval(seconds) }
}

@MainActor
private func waitUntil(_ what: String,
                       timeout: TimeInterval = 3,
                       _ condition: @MainActor () -> Bool) async {
    let limit = Date().addingTimeInterval(timeout)
    while !condition() {
        if Date() > limit { XCTFail("等待超时：\(what)"); return }
        try? await Task.sleep(nanoseconds: 2_000_000)
    }
}

@MainActor
private func waitStarted(_ p: ManualProvider, _ id: UUID, timeout: TimeInterval = 3) async {
    await waitUntil("provider 开始 \(id.uuidString.prefix(8))", timeout: timeout) { p.started(id) }
}

final class SearchSchedulerTests: XCTestCase {

    @MainActor func testNewUIQuerySupersedesPreviousUIQuery() async {
        let a = ManualProvider(nasA)
        let s = SearchScheduler(providers: [a])
        var events = [ProviderEvent]()

        let first = UUID()
        s.submit(text: "旧", queryID: first, owner: .ui) { events.append($0) }
        await waitStarted(a, first)

        let second = UUID()
        s.submit(text: "新", queryID: second, owner: .ui) { events.append($0) }
        await waitStarted(a, second)

        XCTAssertEqual(a.cancelled, [first], "GUI 的新查询必须取消自己的旧查询")
        XCTAssertEqual(s.queuedTotal, 0, "同 owner 取代不能留下排队项")

        XCTAssertTrue(events.contains { $0.queryID == first && $0.state == .cancelled })
    }

    @MainActor func testSameMCPSessionQueuesInsteadOfSuperseding() async {
        let a = ManualProvider(nasA)
        let s = SearchScheduler(providers: [a])
        let owner = SearchOwner.mcp(sessionID: "session-A")

        let first = UUID()
        s.submit(text: "旧", queryID: first, owner: owner) { _ in }
        await waitStarted(a, first)

        let second = UUID()
        s.submit(text: "新", queryID: second, owner: owner) { _ in }

        XCTAssertEqual(a.cancelled, [], "同 session 的连续请求不得互相取消")
        XCTAssertEqual(s.queuedOwners(sourceID: nasA.id), [owner])

        a.release(first)
        await waitStarted(a, second)
    }

    @MainActor func testUIAndMCPDoNotCancelEachOther() async {
        let a = ManualProvider(nasA)
        let s = SearchScheduler(providers: [a])
        var events = [ProviderEvent]()

        let gui = UUID()
        s.submit(text: "用户搜的", queryID: gui, owner: .ui) { events.append($0) }
        await waitStarted(a, gui)

        let agent = UUID()
        s.submit(text: "Agent 搜的", queryID: agent,
                 owner: .mcp(sessionID: "A")) { events.append($0) }

        XCTAssertEqual(a.cancelled, [], "MCP 请求不得取消 GUI 查询")
        XCTAssertEqual(s.runningQuery(sourceID: nasA.id), gui, "正在跑的仍是 GUI 那条")
        XCTAssertEqual(s.queuedOwners(sourceID: nasA.id), [.mcp(sessionID: "A")])

        a.release(gui)
        await waitStarted(a, agent)
        XCTAssertEqual(events.filter { $0.queryID == gui }.map(\.state), [.completed],
                       "GUI 的终态是正常完成，不是被取消")

        a.release(agent)
        await waitUntil("都结束") { s.queuedTotal == 0 && s.runningSources.isEmpty }
        XCTAssertEqual(a.finished, [gui, agent], "两条都真的跑完了")
    }

    @MainActor func testTwoMCPSessionsQueueFIFOWithoutCancelling() async {
        let a = ManualProvider(nasA)
        let s = SearchScheduler(providers: [a])
        let ownerA = SearchOwner.mcp(sessionID: "A")
        let ownerB = SearchOwner.mcp(sessionID: "B")

        let qa = UUID(), qb = UUID()
        s.submit(text: "A", queryID: qa, owner: ownerA) { _ in }
        await waitStarted(a, qa)
        s.submit(text: "B", queryID: qb, owner: ownerB) { _ in }

        XCTAssertEqual(a.cancelled, [], "两个 Agent 之间不得互相取消")
        XCTAssertEqual(s.queuedOwners(sourceID: nasA.id), [ownerB])

        a.release(qa)
        await waitStarted(a, qb)
        a.release(qb)
        await waitUntil("结束") { s.runningSources.isEmpty }

        XCTAssertEqual(a.finished, [qa, qb], "FIFO：先到的先跑")
    }

    @MainActor func testFiveQueriesFromSameOwnerRunSerially() async {
        let a = ManualProvider(nasA)
        let s = SearchScheduler(providers: [a])
        let owner = SearchOwner.mcp(sessionID: "A")

        let ids = (0..<5).map { _ in UUID() }
        for (i, id) in ids.enumerated() {
            s.submit(text: "q\(i)", queryID: id, owner: owner) { _ in }
        }
        await waitStarted(a, ids[0])
        XCTAssertEqual(s.queuedCount(sourceID: nasA.id), 4, "其余 4 条排队，不是被取消")

        for (i, id) in ids.enumerated() {
            await waitStarted(a, id)
            a.release(id)
            await waitUntil("第 \(i) 条完成") { a.finished.contains(id) }
        }

        XCTAssertEqual(a.finished, ids, "五条都跑完，顺序未被打乱")
        XCTAssertEqual(a.cancelled, [], "五条互为兄弟，不应有任何一条被取消")
    }

    @MainActor func testGUITakesNextSlotWithoutPreemptingActive() async {
        let a = ManualProvider(nasA)
        let s = SearchScheduler(providers: [a])

        let activeQuery = UUID()
        s.submit(text: "Agent 在跑", queryID: activeQuery,
                 owner: .mcp(sessionID: "A")) { _ in }
        await waitStarted(a, activeQuery)

        let mcpA = UUID(), mcpB = UUID(), gui = UUID()
        s.submit(text: "A2", queryID: mcpA, owner: .mcp(sessionID: "A")) { _ in }
        s.submit(text: "B", queryID: mcpB, owner: .mcp(sessionID: "B")) { _ in }
        s.submit(text: "用户", queryID: gui, owner: .ui) { _ in }

        XCTAssertEqual(s.runningQuery(sourceID: nasA.id), activeQuery, "正在跑的完全没被动过")
        XCTAssertEqual(s.queuedOwners(sourceID: nasA.id),
                       [.ui, .mcp(sessionID: "A"), .mcp(sessionID: "B")],
                       "GUI 插到队首，但排在 active 之后")
        XCTAssertEqual(a.cancelled, [])

        a.release(activeQuery)
        await waitStarted(a, gui)
        XCTAssertEqual(a.cancelled, [], "插队不是抢占：active 是正常跑完的")
    }

    @MainActor func testQueuedQueryIsRemovedAtDeadlineAndReportsTimeout() async {
        let clock = TestClock()
        let a = ManualProvider(nasA)
        let s = SearchScheduler(providers: [a], now: { clock.now })
        s.queueWaitMs = 1_000
        var events = [ProviderEvent]()

        let active = UUID(), queued = UUID()
        s.submit(text: "在跑", queryID: active, owner: .ui) { events.append($0) }
        await waitStarted(a, active)
        s.submit(text: "排队", queryID: queued, owner: .mcp(sessionID: "A")) { events.append($0) }
        XCTAssertEqual(s.queuedTotal, 1)

        clock.advance(2)
        let expired = s.reapExpired()

        XCTAssertEqual(expired.map(\.queryID), [queued])
        XCTAssertEqual(expired.first?.state, .timedOut)
        XCTAssertEqual(s.queuedTotal, 0, "超时项必须离开队列")
        XCTAssertEqual(s.runningQuery(sourceID: nasA.id), active, "在跑的那条不受影响")
        XCTAssertTrue(events.contains { $0.queryID == queued && $0.state == .timedOut },
                      "调用方必须收到终态，否则界面永远转圈")
    }

    @MainActor func testCancelOwnQueuedQueryEmitsTerminalWithoutTouchingProvider() async {
        let a = ManualProvider(nasA)
        let s = SearchScheduler(providers: [a])
        var events = [ProviderEvent]()

        let gui = UUID(), agent = UUID()
        s.submit(text: "GUI", queryID: gui, owner: .ui) { events.append($0) }
        await waitStarted(a, gui)
        s.submit(text: "Agent", queryID: agent, owner: .mcp(sessionID: "A")) { events.append($0) }

        s.cancel(queryID: agent, requester: .mcp(sessionID: "A"))

        XCTAssertEqual(a.cancelled, [], "取消排队项不应触碰 provider")
        XCTAssertEqual(s.queuedTotal, 0)
        XCTAssertEqual(s.runningQuery(sourceID: nasA.id), gui, "在跑的 GUI 不受影响")
        XCTAssertEqual(events.filter { $0.queryID == agent }.map(\.state), [.cancelled],
                       "排队项被取消也必须收到终态，否则调用方永远 pending")
        XCTAssertEqual(events.filter { $0.queryID == agent }.map(\.isTerminal), [true])
    }

    @MainActor func testBusySourceDoesNotBlockAnotherSource() async {
        let a = ManualProvider(nasA), b = ManualProvider(nasB)
        let s = SearchScheduler(providers: [a, b])

        let slow = UUID()

        s.submit(text: "A 上很慢的一次", queryID: slow, owner: .ui,
                 sources: [nasA.id]) { _ in }
        await waitStarted(a, slow)

        let onB = UUID()
        s.submit(text: "B 上的查询", queryID: onB, owner: .mcp(sessionID: "A")) { _ in }
        await waitStarted(b, onB)

        XCTAssertEqual(s.queuedCount(sourceID: nasB.id), 0, "B 不该排队等 A")
        XCTAssertEqual(a.cancelled, [])
    }

    @MainActor func testContinuousGUITrafficDoesNotLeakQueue() async {
        let clock = TestClock()
        let a = ManualProvider(nasA)
        let s = SearchScheduler(providers: [a], now: { clock.now })
        s.queueWaitMs = 1_000

        let mcpActive = UUID()
        s.submit(text: "Agent", queryID: mcpActive, owner: .mcp(sessionID: "A")) { _ in }
        await waitStarted(a, mcpActive)

        let starving = UUID()
        s.submit(text: "排队的 Agent", queryID: starving, owner: .mcp(sessionID: "B")) { _ in }
        for i in 0..<10 {
            let gui = UUID()
            s.submit(text: "a" + String(repeating: "b", count: i), queryID: gui, owner: .ui) { _ in }
            XCTAssertEqual(s.queuedCount(sourceID: nasA.id), 2,
                           "GUI 的旧排队项被自己取代，队列恒为 2（1 GUI + 1 MCP）")
        }

        clock.advance(2)
        let expired = s.reapExpired()
        XCTAssertEqual(s.queuedTotal, 0, "持续插队不得留下任何泄漏项")
        XCTAssertTrue(expired.contains { $0.queryID == starving }, "MCP 那条到 deadline 必须被移除")
        XCTAssertEqual(expired.count, 2, "GUI 最后那条也在同一次 tick 里超时")
        XCTAssertEqual(s.runningQuery(sourceID: nasA.id), mcpActive, "正在跑的不受 deadline 影响")
    }

    @MainActor func testCancelAllForOwnerRemovesQueuedWorkImmediately() async {
        let a = ManualProvider(nasA)
        let s = SearchScheduler(providers: [a])
        let agent = SearchOwner.mcp(sessionID: "A")

        let active = UUID()
        s.submit(text: "GUI 在跑", queryID: active, owner: .ui) { _ in }
        await waitStarted(a, active)

        let q1 = UUID(), q2 = UUID()
        s.submit(text: "排 1", queryID: q1, owner: agent) { _ in }
        s.submit(text: "排 2", queryID: q2, owner: agent) { _ in }
        XCTAssertEqual(s.queuedTotal, 2)

        s.cancelAll(owner: agent)

        XCTAssertEqual(s.queuedTotal, 0, "会话结束时排队项立刻移除，不必等 deadline")
        XCTAssertEqual(a.cancelled, [], "只清排队项，不动 provider 上正在跑的 GUI 查询")
        XCTAssertEqual(s.runningQuery(sourceID: nasA.id), active)
    }

    @MainActor func testOwnerReachesProviderImplementation() async {
        let a = ManualProvider(nasA)
        let s = SearchScheduler(providers: [a])
        let agent = SearchOwner.mcp(sessionID: "session-X")

        let id = UUID()
        s.submit(text: "x", queryID: id, owner: agent) { _ in }
        await waitStarted(a, id)

        XCTAssertEqual(a.calls.first?.owner, agent, "provider 收到的必须是真实 owner，不是默认的 .ui")
    }

    @MainActor func testOneSubmitFansOutToAllSourcesWithIndependentQueues() async {
        let a = ManualProvider(nasA), b = ManualProvider(nasB)
        let s = SearchScheduler(providers: [a, b])

        let id = UUID()
        s.submit(text: "资料", queryID: id, owner: .ui) { _ in }
        await waitStarted(a, id)
        await waitStarted(b, id)

        XCTAssertEqual(a.calls.map(\.queryID), [id])
        XCTAssertEqual(b.calls.map(\.queryID), [id])
        XCTAssertEqual(s.queuedTotal, 0)
    }

    @MainActor func testSubmitHonoursSourceFilter() async {
        let a = ManualProvider(nasA), b = ManualProvider(nasB)
        let s = SearchScheduler(providers: [a, b])

        let id = UUID()
        s.submit(text: "只搜 A", queryID: id, owner: .ui, sources: [nasA.id]) { _ in }
        await waitStarted(a, id)

        XCTAssertEqual(b.calls.count, 0, "未点名的来源不得收到请求")
        XCTAssertEqual(s.queuedTotal, 0)
    }

    @MainActor func testUISupersedeWhileMCPQueuedDoesNotStallSource() async {
        let a = ManualProvider(nasA)
        let s = SearchScheduler(providers: [a])
        let agent = SearchOwner.mcp(sessionID: "A")

        let gui1 = UUID()
        s.submit(text: "第一轮", queryID: gui1, owner: .ui) { _ in }
        await waitStarted(a, gui1)

        let agentQuery = UUID()
        s.submit(text: "Agent", queryID: agentQuery, owner: agent) { _ in }
        XCTAssertEqual(s.queuedOwners(sourceID: nasA.id), [agent])

        let gui2 = UUID()
        s.submit(text: "第二轮", queryID: gui2, owner: .ui) { _ in }

        XCTAssertEqual(a.cancelled, [gui1], "只取消自己的旧查询")
        XCTAssertNil(s.runningQuery(sourceID: nasA.id), "旧查询已退出执行位")
        XCTAssertEqual(s.cancellingQuery(sourceID: nasA.id), gui1,
                       "但它还占着槽位——cancel 不等于 finished")
        XCTAssertEqual(s.queuedOwners(sourceID: nasA.id), [.ui, agent],
                       "新 GUI 插队首，MCP 仍排在它后面")

        await waitStarted(a, gui2)
        a.release(gui2)
        await waitStarted(a, agentQuery)
        a.release(agentQuery)
        await waitUntil("全部结束") { s.runningSources.isEmpty && s.cancellingSources.isEmpty }

        XCTAssertEqual(a.finished, [gui1, gui2, agentQuery],
                       "三轮都真的跑过（gui1 被取消后返回）")
        XCTAssertFalse(a.cancelled.contains(agentQuery), "MCP 那条从未被 UI 取消")
        XCTAssertEqual(s.queuedTotal, 0)
    }

    @MainActor func testSupersededQueuedQueryReceivesCancelledTerminal() async {
        let a = ManualProvider(nasA)
        let s = SearchScheduler(providers: [a])
        var events = [ProviderEvent]()

        let active = UUID()
        s.submit(text: "Agent", queryID: active, owner: .mcp(sessionID: "A")) { events.append($0) }
        await waitStarted(a, active)

        let gui1 = UUID()
        s.submit(text: "第一轮", queryID: gui1, owner: .ui) { events.append($0) }
        XCTAssertEqual(s.queuedTotal, 1)

        let gui2 = UUID()
        s.submit(text: "第二轮", queryID: gui2, owner: .ui) { events.append($0) }

        let gui1Events = events.filter { $0.queryID == gui1 }
        XCTAssertEqual(gui1Events.map(\.state), [.cancelled],
                       "被取代的排队项必须恰好收到一个 cancelled 终态")
        XCTAssertEqual(gui1Events.map(\.isTerminal), [true])
        XCTAssertNil(gui1Events.first?.message,
                     "被新输入取代是正常路径，不能塞 message——App 层会把它当用户可见警告")
        XCTAssertEqual(s.queuedOwners(sourceID: nasA.id), [.ui])
        XCTAssertFalse(a.cancelled.contains(gui1), "它从没进过 provider，不该取消 provider")
    }

    @MainActor func testCancelAllNeverStartsTheOwnersQueuedWork() async {
        let a = ManualProvider(nasA)
        a.cancelDefersReturn = true
        let s = SearchScheduler(providers: [a])
        let agent = SearchOwner.mcp(sessionID: "A")
        var events = [ProviderEvent]()

        let q1 = UUID(), q2 = UUID()
        s.submit(text: "在跑", queryID: q1, owner: agent) { events.append($0) }
        await waitStarted(a, q1)
        s.submit(text: "排队", queryID: q2, owner: agent) { events.append($0) }
        XCTAssertEqual(s.queuedTotal, 1)

        s.cancelAll(owner: agent)

        XCTAssertEqual(s.queuedTotal, 0, "排队项立刻移除，不必等 deadline")
        XCTAssertEqual(events.filter { $0.queryID == q2 }.map(\.state), [.cancelled],
                       "排队的 q2 必须有终态")
        XCTAssertFalse(a.started(q2), "★ 排队的 q2 绝对不能因为 drain 被启动")
        XCTAssertEqual(a.cancelled, [q1], "只对真正在跑的那条请求 provider 取消")
        XCTAssertEqual(s.cancellingQuery(sourceID: nasA.id), q1,
                       "q1 还占着槽位，等它真正返回")

        a.release(q1)
        await waitUntil("槽位释放") { s.cancellingQuery(sourceID: nasA.id) == nil }
        XCTAssertFalse(a.started(q2), "★ 释放槽位后也不得启动已被取消的 q2")
        XCTAssertTrue(s.runningSources.isEmpty)
        XCTAssertEqual(a.finished, [q1])
    }

    @MainActor func testNewQueryWaitsForCancellingSearchToActuallyReturn() async {
        let a = ManualProvider(nasA)
        a.cancelDefersReturn = true
        let s = SearchScheduler(providers: [a])
        var events = [ProviderEvent]()

        let old = UUID()
        s.submit(text: "旧", queryID: old, owner: .ui) { events.append($0) }
        await waitStarted(a, old)

        s.cancel(queryID: old, requester: .ui)
        XCTAssertEqual(s.cancellingQuery(sourceID: nasA.id), old)
        XCTAssertNil(s.runningQuery(sourceID: nasA.id))
        XCTAssertEqual(a.cancelled, [old])

        let new = UUID()
        s.submit(text: "新", queryID: new, owner: .ui) { events.append($0) }

        XCTAssertEqual(a.calls.count, 1, "★ 旧查询还在退出，新查询绝不能进 provider")
        XCTAssertFalse(a.started(new))
        XCTAssertEqual(a.cancelled, [old], "已在取消中的项不得被重复取消（provider.cancel 不幂等）")

        a.release(old)
        await waitStarted(a, new)
        XCTAssertEqual(a.calls.count, 2)
        XCTAssertEqual(a.calls.map(\.queryID), [old, new], "顺序不能颠倒")
        a.release(new)
        await waitUntil("全部结束") { s.runningSources.isEmpty && s.cancellingSources.isEmpty }

        let oldTerminals = events.filter { $0.queryID == old && $0.isTerminal }
        XCTAssertEqual(oldTerminals.map(\.state), [.cancelled],
                       "在跑阶段被取消也必须恰好收到一个终态——否则调用方永远 pending")
        XCTAssertEqual(oldTerminals.map(\.isMetadataUpdate), [false])
        XCTAssertNil(oldTerminals.first?.message,
                     "取消是正常路径，message 必须是 nil（App 层会把非空 message 当用户可见警告）")
    }

    @MainActor func testCrossOwnerCancelIsRejected() async {
        let a = ManualProvider(nasA)
        let s = SearchScheduler(providers: [a])

        let gui = UUID()
        s.submit(text: "GUI 的", queryID: gui, owner: .ui) { _ in }
        await waitStarted(a, gui)

        let intruder = SearchOwner.mcp(sessionID: "A")
        s.cancel(queryID: gui, requester: intruder)

        XCTAssertEqual(a.cancelled, [], "跨 owner 取消绝不能到 provider")
        XCTAssertEqual(s.runningQuery(sourceID: nasA.id), gui, "GUI 的查询仍在跑")
        XCTAssertNil(s.cancellingQuery(sourceID: nasA.id))
        XCTAssertEqual(s.rejectedCancelCount, 1, "拒绝必须可观测，不能静默")
        XCTAssertEqual(s.lastRejectedCancel?.requester, intruder)
        XCTAssertEqual(s.lastRejectedCancel?.targetOwner, .ui)
        XCTAssertEqual(s.lastRejectedCancel?.queryID, gui)
        XCTAssertEqual(s.lastRejectedCancel?.sourceID, nasA.id)

        let queued = UUID()
        s.submit(text: "排队的", queryID: queued, owner: .ui) { _ in }
        s.cancel(queryID: queued, requester: intruder)
        XCTAssertEqual(s.queuedTotal, 1, "跨 owner 不得从队列里移除")
        XCTAssertEqual(s.rejectedCancelCount, 2)
    }

    @MainActor func testSupersedeDoesNotCancelAlreadyCompletedQuery() async {
        let a = ManualProvider(nasA)
        let s = SearchScheduler(providers: [a])

        let first = UUID()
        s.submit(text: "第一轮", queryID: first, owner: .ui) { _ in }
        await waitStarted(a, first)
        a.release(first)
        await waitUntil("第一轮彻底结束") {
            s.runningSources.isEmpty && s.cancellingSources.isEmpty && s.queuedTotal == 0
        }

        let second = UUID()
        s.submit(text: "第二轮", queryID: second, owner: .ui) { _ in }
        await waitStarted(a, second)

        XCTAssertEqual(a.cancelled, [], "已完成的旧查询不得被再次取消")
        XCTAssertEqual(a.finished, [first])
    }
}
