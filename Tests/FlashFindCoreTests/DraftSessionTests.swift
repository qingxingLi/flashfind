import XCTest
@testable import FlashFindCore

@MainActor
final class DraftSessionTests: XCTestCase {

    private final class RecordingBridge: MyNASBridgeTransport {
        var commands: [(name: String, fields: [String: Any])] = []

        var selectScopeState = "scopeReady"

        var holdSelectScope = false
        private var selectScopeGate: CheckedContinuation<Void, Never>?

        func releaseGate() {
            let pending = selectScopeGate
            selectScopeGate = nil
            pending?.resume()
        }

        func request(_ command: String, sourceID: String, queryID: String,
                     fields: [String: Any], event: (([String: Any]) -> Void)?) async throws -> [String: Any] {
            commands.append((command, fields))
            switch command {
            case "discover": return ["event": "capabilities"]
            case "login": return ["event": "authState", "state": "scopeReady", "isManager": false]
            case "selectScope":
                if holdSelectScope {
                    await withCheckedContinuation { selectScopeGate = $0 }
                }
                return ["event": "scopeState", "state": selectScopeState,
                                        "scopes": fields["scopes"] ?? []]
            case "disconnect": return ["event": "sourceState", "state": "disconnected"]
            default: return [:]
            }
        }

        var disconnectCount: Int { commands.filter { $0.name == "disconnect" }.count }
        var selectScopeCalls: [[String: Any]] {
            commands.filter { $0.name == "selectScope" }.map(\.fields)
        }
    }

    private func connectedProvider(_ bridge: RecordingBridge,
                                   scopes: [String] = ["/A0002"]) async throws -> NASSearchProvider {
        let config = NASSourceConfig(vendor: .openlist, host: "openlist.example.invalid",
                                     port: 443, username: "tester", scopes: scopes)
        let provider = NASSearchProvider(bridge: bridge, config: config, port: 443)
        try await provider.login(account: "tester", password: "p")
        _ = try await provider.selectScopes(scopes)
        XCTAssertTrue(provider.ready, "前置：这台来源应当已就绪")
        return provider
    }

    func testBorrowedSessionAllowsScopeEditing() async throws {
        let bridge = RecordingBridge()
        let provider = try await connectedProvider(bridge)
        let session = DraftSession.borrowed(provider)
        XCTAssertTrue(session.canEditScopes,
                      "编辑已连接的来源时，借来的活会话必须能改搜索位置")
        XCTAssertNotNil(session.provider)
    }

    func testEmptySessionCannotEditScopes() {
        XCTAssertFalse(DraftSession.none.canEditScopes, "还没连上就不该能勾选")
        XCTAssertNil(DraftSession.none.provider)
    }

    func testWizardSessionAllowsScopeEditing() async throws {
        let bridge = RecordingBridge()
        let provider = try await connectedProvider(bridge)
        XCTAssertTrue(DraftSession.wizard(provider).canEditScopes)
    }

    func testReleasingBorrowedSessionNeverDisconnectsIt() async throws {
        let bridge = RecordingBridge()
        let provider = try await connectedProvider(bridge)
        let session = DraftSession.borrowed(provider)

        let note = await session.release(persistedScopes: ["/A0002"])

        XCTAssertNil(note, "范围没变过，收尾应当干净")
        XCTAssertEqual(bridge.disconnectCount, 0,
                       "借来的会话是用户正在用的连接，取消编辑绝不能把它断开")
        XCTAssertTrue(provider.ready, "断开后 ready 会翻成 false —— 用户会看到来源掉线")
    }

    func testReleasingWizardSessionDisconnectsIt() async throws {
        let bridge = RecordingBridge()
        let provider = try await connectedProvider(bridge)
        let session = DraftSession.wizard(provider)

        let note = await session.release(persistedScopes: [])

        XCTAssertNil(note)
        XCTAssertEqual(bridge.disconnectCount, 1, "自己建的会话离开时必须断开")
        XCTAssertFalse(provider.ready)
    }

    func testReleasingBorrowedSessionRestoresSavedScopes() async throws {
        let bridge = RecordingBridge()
        let provider = try await connectedProvider(bridge, scopes: ["/A0002"])

        _ = try await provider.selectScopes(["/A0002", "/A0123"])
        XCTAssertEqual(provider.config.scopes, ["/A0002", "/A0123"], "前置：活会话范围已改")

        let note = await DraftSession.borrowed(provider).release(persistedScopes: ["/A0002"])

        XCTAssertNil(note, "回滚应当成功")
        XCTAssertEqual(provider.config.scopes, ["/A0002"],
                       "取消编辑后，活会话必须回到已保存的范围")
        XCTAssertEqual(bridge.selectScopeCalls.last?["scopes"] as? [String], ["/A0002"],
                       "回滚必须真的发到核心，不能只改本地字段")
        XCTAssertEqual(bridge.disconnectCount, 0, "回滚不等于断开")
    }

    func testReleasingUnchangedBorrowedSessionTouchesNothing() async throws {
        let bridge = RecordingBridge()
        let provider = try await connectedProvider(bridge, scopes: ["/A0002"])
        let before = bridge.commands.count

        let note = await DraftSession.borrowed(provider).release(persistedScopes: ["/A0002"])

        XCTAssertNil(note)
        XCTAssertEqual(bridge.commands.count, before, "范围没变就不该再打扰核心")
    }

    func testReleasingBorrowedSessionReportsWhenRestoreIsRejected() async throws {
        let bridge = RecordingBridge()
        let provider = try await connectedProvider(bridge, scopes: ["/A0002"])
        _ = try await provider.selectScopes(["/A0002", "/A0123"])
        bridge.selectScopeState = "scopeDenied"

        let note = await DraftSession.borrowed(provider).release(persistedScopes: ["/A0002"])

        let message = try XCTUnwrap(note, "核心没确认回滚时必须给出说明")
        XCTAssertTrue(message.contains("重新连接"), "要给用户一个明确的下一步，实际：\(message)")
    }

    private func waitUntil(_ condition: @MainActor () -> Bool, timeout: TimeInterval = 5) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    func testCancelWhileScopeChangeInFlightStillRestoresSavedScopes() async throws {
        let bridge = RecordingBridge()
        let provider = try await connectedProvider(bridge, scopes: ["/A0002"])
        bridge.holdSelectScope = true

        let edit = Task { try await provider.selectScopes(["/A0002", "/A0123"]) }
        await waitUntil { provider.hasScopeMutationInFlight }
        XCTAssertTrue(provider.hasScopeMutationInFlight, "前置：确有在途的改范围请求")
        XCTAssertEqual(provider.config.scopes, ["/A0002"], "前置：响应还没回来，范围仍显示旧值")

        let release = Task { await DraftSession.borrowed(provider).release(persistedScopes: ["/A0002"]) }

        await waitUntil { provider.scopeMutationWaiterCount > 0 }
        XCTAssertEqual(provider.scopeMutationWaiterCount, 1,
                       "取消必须真的等在在途请求上，而不是扫一眼就走")
        bridge.holdSelectScope = false
        bridge.releaseGate()
        _ = try await edit.value
        let note = await release.value

        XCTAssertNil(note, "回滚应当成功")
        XCTAssertEqual(provider.config.scopes, ["/A0002"],
                       "取消编辑后，活会话必须回到已保存的范围（在途请求也要算进去）")
        XCTAssertEqual(bridge.selectScopeCalls.last?["scopes"] as? [String], ["/A0002"],
                       "回滚必须真的发到核心")
        XCTAssertEqual(bridge.disconnectCount, 0, "回滚仍然不等于断开")
    }

    func testStaleRollbackDoesNotOverrideLaterSave() async throws {
        let bridge = RecordingBridge()
        let provider = try await connectedProvider(bridge, scopes: ["/A0002"])
        _ = try await provider.selectScopes(["/A0002", "/A0123"])

        bridge.holdSelectScope = true
        let rollback = Task { await DraftSession.borrowed(provider).release(persistedScopes: ["/A0002"]) }

        await waitUntil { (bridge.selectScopeCalls.last?["scopes"] as? [String]) == ["/A0002"] }

        bridge.holdSelectScope = false
        _ = try await provider.selectScopes(["/B0007"])
        bridge.releaseGate()
        let note = await rollback.value

        XCTAssertNil(note)
        XCTAssertEqual(provider.config.scopes, ["/B0007"],
                       "迟到的回滚不许覆盖之后发起的那次保存")
    }

    func testTeardownGivesUpWhenANewerSaveLandsWhileItIsWaiting() async throws {
        let bridge = RecordingBridge()
        let provider = try await connectedProvider(bridge, scopes: ["/A0002"])
        bridge.holdSelectScope = true
        let edit = Task { try await provider.selectScopes(["/A0123"]) }
        await waitUntil { provider.hasScopeMutationInFlight }
        XCTAssertTrue(provider.hasScopeMutationInFlight, "前置：旧编辑的改范围请求还在飞")

        let cancel = Task { await DraftSession.borrowed(provider).release(persistedScopes: ["/A0002"]) }
        await waitUntil { provider.scopeMutationWaiterCount > 0 }
        XCTAssertEqual(provider.scopeMutationWaiterCount, 1, "前置：取消已挂在旧请求上等待")

        bridge.holdSelectScope = false
        _ = try await provider.selectScopes(["/B0007"])
        bridge.releaseGate()
        _ = try await edit.value
        let note = await cancel.value

        XCTAssertNil(note, "旧收尾让位给新的保存，不该报失败")
        XCTAssertEqual(provider.config.scopes, ["/B0007"],
                       "旧取消不许把范围拽回上一轮的已保存值")
        XCTAssertEqual(bridge.selectScopeCalls.last?["scopes"] as? [String], ["/B0007"],
                       "核心收到的最后一次范围必须是新保存的那份（配置与核心要一致）")
        XCTAssertEqual(bridge.disconnectCount, 0, "借用会话仍然不许被取消编辑断开")
    }

    func testNextDraftAdoptsScopesOnlyAfterPendingTeardownSettles() async throws {
        let bridge = RecordingBridge()
        let provider = try await connectedProvider(bridge, scopes: ["/A0002"])

        _ = try await provider.selectScopes(["/A0002", "/A0123"])
        XCTAssertEqual(provider.config.scopes, ["/A0002", "/A0123"], "前置：旧草稿已改范围")

        let ticket = provider.beginTeardown()
        XCTAssertTrue(provider.hasPendingTeardown, "同步认领后这台来源上必须看得见未落定的收尾")
        bridge.holdSelectScope = true
        let cancel = Task {
            defer { provider.endTeardown() }
            return await DraftSession.borrowed(provider).release(persistedScopes: ["/A0002"], ticket: ticket)
        }

        await waitUntil { (bridge.selectScopeCalls.last?["scopes"] as? [String]) == ["/A0002"] }
        XCTAssertTrue(provider.hasPendingTeardown, "收尾还没落定，下一草稿不许看成可用")

        XCTAssertEqual(provider.config.scopes, ["/A0002", "/A0123"],
                       "（反证）不等收尾就复制 = 复制一份即将被回滚掉的范围")

        let opener = Task { @MainActor in
            await provider.drainTeardown()
            return provider.config.scopes
        }
        await waitUntil { provider.hasTeardownWaiters }
        XCTAssertTrue(provider.hasTeardownWaiters,
                      "下一草稿必须真的挂在收尾上等它落定，而不是扫一眼就走")
        bridge.holdSelectScope = false
        bridge.releaseGate()
        let adopted = await opener.value
        let note = await cancel.value

        XCTAssertNil(note, "回滚应当成功")
        XCTAssertEqual(adopted, ["/A0002"],
                       "新草稿复制进来的必须是回滚**之后**的范围，不是即将失效的那份")
        XCTAssertEqual(provider.config.scopes, ["/A0002"], "配置与活会话要一致")
        XCTAssertEqual(bridge.selectScopeCalls.last?["scopes"] as? [String], ["/A0002"],
                       "核心最后收到的范围也要一致")
        XCTAssertEqual(bridge.disconnectCount, 0, "借用会话仍然不许被断开")
        XCTAssertFalse(provider.hasPendingTeardown, "收尾落定后必须摘掉这面旗")
    }

    func testTeardownClaimedBeforeItsTaskStartsIsNotOverriddenByLaterEdit() async throws {
        let bridge = RecordingBridge()
        let provider = try await connectedProvider(bridge, scopes: ["/A0002"])
        _ = try await provider.selectScopes(["/A0002", "/A0123"])

        let ticket = provider.beginTeardown()

        _ = try await provider.selectScopes(["/B0007"])

        let note = await DraftSession.borrowed(provider).release(persistedScopes: ["/A0002"], ticket: ticket)
        provider.endTeardown()

        XCTAssertNil(note, "归属已经转移，旧收尾让位，不该报失败")
        XCTAssertEqual(provider.config.scopes, ["/B0007"],
                       "晚出发的旧收尾不许拿上一轮的已保存值盖掉新的编辑")
        XCTAssertEqual(bridge.selectScopeCalls.last?["scopes"] as? [String], ["/B0007"],
                       "核心最后收到的必须是新的那一份")
    }

    func testDrainHasNoBlindTimeoutEscapeHatch() throws {

        let path = String(describing: #filePath)
            .replacingOccurrences(of: "Tests/FlashFindCoreTests/DraftSessionTests.swift",
                                  with: "Sources/FlashFindCore/ScopeGates.swift")
        let source = try String(contentsOfFile: path, encoding: .utf8)
        for type in ["ScopeMutationGate", "TeardownGate"] {
            let body = try XCTUnwrap(braceBlock(after: "class \(type)", in: source),
                                     "找不到 \(type) 的实现")
            XCTAssertFalse(body.contains("Task.sleep"),
                           "\(type)：收尾不许自造定时放行：那只是把「慢响应」这条真实路径继续当缺陷留着")
            XCTAssertFalse(body.contains("timeout"),
                           "\(type)：收尾不许带自己的时限，只能等核心命令真正落定")
            XCTAssertTrue(body.contains("withCheckedContinuation"),
                          "\(type)：必须挂在在途请求上等它真正落定")
        }
    }

    func testBindForCommitConfirmsScopesBeforeSave() async throws {
        let bridge = RecordingBridge()
        let provider = try await connectedProvider(bridge, scopes: ["/A0002"])
        let session = DraftSession.borrowed(provider)

        let note = await session.bindScopesForCommit(["/A0002", "/B0007"])

        XCTAssertNil(note, "核心确认之后才允许落盘")
        XCTAssertEqual(Set(provider.config.scopes), ["/A0002", "/B0007"],
                       "绑定成功必须真的生效——否则「已保存」又是空的")
    }

    func testBindForCommitRejectionIsReportedNotSwallowed() async throws {
        let bridge = RecordingBridge()
        let provider = try await connectedProvider(bridge, scopes: ["/A0002"])
        bridge.selectScopeState = "scopeDenied"
        let session = DraftSession.borrowed(provider)

        let message = await session.bindScopesForCommit(["/A0002", "/B0007"])

        let note = try XCTUnwrap(message, "绑定被拒必须给出说明：吞掉就是「已保存但搜不到」")
        XCTAssertTrue(note.contains("没有保存"),
                      "要明确告诉用户这份配置**没有**存下去，实际：\(note)")
        XCTAssertEqual(provider.config.scopes, ["/A0002"],
                       "被拒时核心仍是旧范围 —— 调用方据此不落盘")
    }

    func testBindForCommitSkipsWhenAlreadyAligned() async throws {
        let bridge = RecordingBridge()
        let provider = try await connectedProvider(bridge, scopes: ["/A0002"])
        let before = bridge.selectScopeCalls.count
        let session = DraftSession.borrowed(provider)

        let note = await session.bindScopesForCommit(["/A0002"])

        XCTAssertNil(note)
        XCTAssertEqual(bridge.selectScopeCalls.count, before, "一致时不必再发一次绑定")
    }

    func testBindForCommitWaitsForPendingTeardown() async throws {
        let bridge = RecordingBridge()
        let provider = try await connectedProvider(bridge, scopes: ["/A0002"])
        _ = provider.beginTeardown()
        let session = DraftSession.borrowed(provider)

        let bind = Task { await session.bindScopesForCommit(["/B0007"]) }
        await waitUntil { provider.hasTeardownWaiters }
        XCTAssertTrue(provider.hasTeardownWaiters,
                      "上一轮收尾没落定之前，提交不许抢先发绑定")
        provider.endTeardown()

        let result = await bind.value
        XCTAssertNil(result, "收尾落定之后绑定应当成功")
        XCTAssertEqual(provider.config.scopes, ["/B0007"],
                       "收尾落定之后，这一轮提交的范围才是最终值")
    }

    private func braceBlock(after marker: String, in text: String) -> String? {
        guard let range = text.range(of: marker),
              let start = text[range.upperBound...].firstIndex(of: "{") else { return nil }
        var depth = 0
        var index = start
        while index < text.endIndex {
            if text[index] == "{" { depth += 1 }
            else if text[index] == "}" {
                depth -= 1
                if depth == 0 { return String(text[start...index]) }
            }
            index = text.index(after: index)
        }
        return nil
    }
}
