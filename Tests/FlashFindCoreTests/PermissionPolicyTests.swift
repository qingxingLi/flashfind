import XCTest
@testable import FlashFindCore

private func codeOnly(_ source: String) -> String {
    source.split(separator: "\n", omittingEmptySubsequences: false)
        .map { line -> String in
            guard let range = line.range(of: "//") else { return String(line) }
            return String(line[line.startIndex..<range.lowerBound])
        }
        .joined(separator: "\n")
}

private final class CountingClientPreferences: ClientPreferences {
    private var values: [String: Any] = [:]
    private(set) var writeCount = 0

    func object(forKey key: String) -> Any? { values[key] }

    func set(_ value: Any?, forKey key: String) {
        writeCount += 1
        values[key] = value
    }

    func resetWrites() { writeCount = 0 }
}

final class PermissionPolicyTests: XCTestCase {

    private let mac = "local_mac"
    private let work = "src_nas_work"
    private let home = "src_nas_home"

    private let finance = "src_nas_finance"

    private var existingAll: Set<String> { [mac, work, home, finance] }

    func testMasterSwitchOffDeniesEveryCombination() {
        let allowlists: [Set<String>] = [[], [mac], [mac, work], [mac, work, home, finance]]
        let requests: [[String]?] = [nil, [], [mac], [finance], [mac, finance]]

        for allowed in allowlists {
            for requested in requests {
                let decision = PermissionPolicy.decision(mcpEnabled: false,
                                                         allowedSources: allowed,
                                                         requested: requested,
                                                         existing: existingAll)
                guard case .deny(let code, _) = decision else {
                    return XCTFail("总开关关着却放行了：allowed=\(allowed.sorted()) requested=\(String(describing: requested))")
                }
                XCTAssertEqual(code, .mcpDisabled,
                               "allowed=\(allowed.sorted()) requested=\(String(describing: requested))")
            }
        }
    }

    func testEnabledWithEmptyAllowlistIsMcpDisabled() {
        for requested in [nil, [mac], [finance]] as [[String]?] {
            let decision = PermissionPolicy.decision(mcpEnabled: true,
                                                     allowedSources: [],
                                                     requested: requested,
                                                     existing: existingAll)
            guard case .deny(let code, _) = decision else {
                return XCTFail("allowlist 为空却放行了：requested=\(String(describing: requested))")
            }
            XCTAssertEqual(code, .mcpDisabled)
        }
    }

    func testAllAllowlistedSourcesDeletedIsMcpDisabled() {
        let decision = PermissionPolicy.decision(mcpEnabled: true,
                                                 allowedSources: [home],
                                                 requested: nil,
                                                 existing: [mac, work])
        guard case .deny(let code, _) = decision else { return XCTFail("已无可用来源却放行了") }
        XCTAssertEqual(code, .mcpDisabled)
    }

    func testMissingRequestSearchesAllowlistNotEverything() {
        let decision = PermissionPolicy.decision(mcpEnabled: true,
                                                 allowedSources: [mac],
                                                 requested: nil,
                                                 existing: existingAll)
        guard case .allow(let sources, let warnings) = decision else {
            return XCTFail("allowlist 非空却拒绝了：\(decision)")
        }
        XCTAssertEqual(Set(sources), [mac])

        XCTAssertFalse(sources.contains(work))
        XCTAssertFalse(sources.contains(home))
        XCTAssertFalse(sources.contains(finance))
        XCTAssertTrue(warnings.isEmpty, "没点名任何来源，就不该产生任何 warning（warnings 也不许列举未授权来源）")
    }

    func testDeletedAllowlistedSourceIsNotReturned() {
        let decision = PermissionPolicy.decision(mcpEnabled: true,
                                                 allowedSources: [mac, home],
                                                 requested: nil,
                                                 existing: [mac, work])
        guard case .allow(let sources, _) = decision else { return XCTFail("\(decision)") }
        XCTAssertEqual(Set(sources), [mac])
        XCTAssertFalse(sources.contains(home), "已删除的来源不许出现在结果里")
    }

    func testExplicitRequestOfAuthorizedSourcesIsAllowed() {
        let decision = PermissionPolicy.decision(mcpEnabled: true,
                                                 allowedSources: [mac, work],
                                                 requested: [work, mac],
                                                 existing: existingAll)
        guard case .allow(let sources, let warnings) = decision else { return XCTFail("\(decision)") }
        XCTAssertEqual(Set(sources), [mac, work])
        XCTAssertTrue(warnings.isEmpty)
    }

    func testExplicitRequestMixingDeniedSourceDegradesToWarning() {
        let decision = PermissionPolicy.decision(mcpEnabled: true,
                                                 allowedSources: [mac],
                                                 requested: [mac, finance],
                                                 existing: existingAll)
        guard case .allow(let sources, let warnings) = decision else {
            return XCTFail("有一条合法来源就应当放行并按 §4.2.1 降级：\(decision)")
        }
        XCTAssertEqual(Set(sources), [mac])
        XCTAssertEqual(warnings, ["source_denied:\(finance)"])
    }

    func testExplicitRequestEntirelyDeniedIsSourceDenied() {
        let decision = PermissionPolicy.decision(mcpEnabled: true,
                                                 allowedSources: [mac, work],
                                                 requested: [finance],
                                                 existing: existingAll)
        guard case .deny(let code, let message) = decision else { return XCTFail("应当拒绝：\(decision)") }
        XCTAssertEqual(code, .sourceDenied)
        XCTAssertFalse(message.contains(finance), "拒绝信息里不许出现来源 id")

        for id in [mac, work, home, finance] {
            XCTAssertFalse(message.contains(id), "拒绝信息里出现了来源 id：\(id)")
        }
    }

    func testDenyMessageDoesNotDistinguishUnknownFromUnauthorized() {
        func decision(for id: String) -> PermissionDecision {
            PermissionPolicy.decision(mcpEnabled: true, allowedSources: [mac],
                                      requested: [id], existing: existingAll)
        }
        guard case .deny(let codeA, let messageA) = decision(for: finance),
              case .deny(let codeB, let messageB) = decision(for: "src_does_not_exist") else {
            return XCTFail("两种情况都应当拒绝")
        }
        XCTAssertEqual(codeA, codeB)
        XCTAssertEqual(messageA, messageB, "code 与文案都必须一致，否则可以据此枚举 source_id")
    }

    func testExplicitlyRequestingDeletedSourceIsDeniedLikeUnauthorized() {
        let deleted = PermissionPolicy.decision(mcpEnabled: true, allowedSources: [mac, home],
                                                requested: [home], existing: [mac])
        let unauthorized = PermissionPolicy.decision(mcpEnabled: true, allowedSources: [mac],
                                                     requested: [finance], existing: existingAll)
        guard case .deny(let codeA, let msgA) = deleted,
              case .deny(let codeB, let msgB) = unauthorized else {
            return XCTFail("两种情况都应当拒绝")
        }
        XCTAssertEqual(codeA, .sourceDenied)
        XCTAssertEqual(codeA, codeB)
        XCTAssertEqual(msgA, msgB)
    }

    func testEmptyRequestedArrayFailsClosed() {
        let decision = PermissionPolicy.decision(mcpEnabled: true,
                                                 allowedSources: [mac, work],
                                                 requested: [],
                                                 existing: existingAll)
        guard case .deny(let code, _) = decision else {
            return XCTFail("requested 为空数组却当成了「没传」：\(decision)")
        }
        XCTAssertEqual(code, .sourceDenied)
    }

    func testDuplicatesAndOrderAreNormalized() {
        let a = PermissionPolicy.decision(mcpEnabled: true, allowedSources: [mac, work],
                                          requested: [work, mac, work], existing: existingAll)
        let b = PermissionPolicy.decision(mcpEnabled: true, allowedSources: [mac, work],
                                          requested: [mac, work], existing: existingAll)
        XCTAssertEqual(a, b)
        guard case .allow(let sources, _) = a else { return XCTFail("\(a)") }
        XCTAssertEqual(sources, [mac, work], "去重后按 id 排序")
    }

    func testAllowResultIsAlwaysSubsetOfAllowlistAndExisting() {
        let pool = [mac, work, home, finance, "src_ghost"]
        var seed: UInt64 = 0x5DEE_CE66_D
        func next() -> UInt64 {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return seed
        }
        func subset() -> Set<String> {
            var out = Set<String>()
            for id in pool where next() % 3 == 0 { out.insert(id) }
            return out
        }

        for _ in 0..<300 {
            let allowed = subset()
            let existing = subset()
            var requested: [String]? = nil
            if next() % 2 == 0 {
                requested = (0..<Int(next() % 4)).map { _ in pool[Int(next() % UInt64(pool.count))] }
            }
            let decision = PermissionPolicy.decision(mcpEnabled: true, allowedSources: allowed,
                                                     requested: requested, existing: existing)
            XCTAssertEqual(decision,
                           PermissionPolicy.decision(mcpEnabled: true, allowedSources: allowed,
                                                     requested: requested, existing: existing),
                           "同样的输入必须得到同样的结果")
            switch decision {
            case .allow(let sources, let warnings):
                let usable = allowed.intersection(existing)
                XCTAssertFalse(sources.isEmpty, "放行却没有任何来源：allowed=\(allowed) existing=\(existing)")
                XCTAssertTrue(Set(sources).isSubset(of: usable),
                              "放行了不该放行的来源：\(sources) usable=\(usable.sorted())")
                for warning in warnings {
                    let parts = warning.split(separator: ":", maxSplits: 1).map(String.init)
                    XCTAssertEqual(parts.count, 2)
                    XCTAssertEqual(parts[0], "source_denied")
                    XCTAssertEqual(requested?.contains(parts[1]), true,
                                   "warning 里出现了 Agent 没点过的来源：\(warning)")
                }
            case .deny(let code, let message):
                XCTAssertTrue(code == .mcpDisabled || code == .sourceDenied)
                for id in pool { XCTAssertFalse(message.contains(id)) }
            }
        }
    }

    func testRevocationAppliesToTheVeryNextDecision() {
        var settings = AIAccessSettings(isEnabled: true, allowedSources: [mac, work])
        guard case .allow(let before, _) = settings.decision(requested: nil, existing: existingAll) else {
            return XCTFail("初始应当放行")
        }
        XCTAssertEqual(Set(before), [mac, work])

        settings = settings.settingSource(work, allowed: false)
        guard case .allow(let after, _) = settings.decision(requested: nil, existing: existingAll) else {
            return XCTFail("还剩一个来源，应当放行")
        }
        XCTAssertEqual(Set(after), [mac])
        XCTAssertFalse(after.contains(work), "撤销后立刻不得再出现")
    }

    func testDefaultsAreOffAndNothingIsPreselected() {
        let initial = AIAccessSettings.initial
        XCTAssertFalse(initial.isEnabled, "总开关默认 OFF")
        XCTAssertTrue(initial.allowedSources.isEmpty, "首次不得预勾任何来源")

        let preferences = InMemoryClientPreferences()
        let loaded = AIAccessStore.load(from: preferences)
        XCTAssertEqual(loaded, initial, "没存过 = 默认值，不是别的什么")
    }

    func testTurningOnPreselectsNothing() {
        let on = AIAccessSettings.initial.settingEnabled(true)
        XCTAssertTrue(on.isEnabled)
        XCTAssertTrue(on.allowedSources.isEmpty)
        XCTAssertFalse(on.canSave, "开着但一个都没勾 → 保存按钮必须不可点")
    }

    func testDisabledStateIsAlwaysSavable() {
        XCTAssertTrue(AIAccessSettings.initial.canSave)
        XCTAssertTrue(AIAccessSettings(isEnabled: false, allowedSources: []).canSave)
    }

    func testSelectingOneSourceMakesItSavable() {
        let settings = AIAccessSettings.initial.settingEnabled(true).settingSource(mac, allowed: true)
        XCTAssertTrue(settings.canSave)
    }

    func testDeselectingLastSourceBlocksSaving() {
        var settings = AIAccessSettings.initial.settingEnabled(true).settingSource(mac, allowed: true)
        XCTAssertTrue(settings.canSave)
        settings = settings.settingSource(mac, allowed: false)
        XCTAssertFalse(settings.canSave, "取消最后一个来源后就不该还能保存")
    }

    func testStoreRefusesToPersistEnabledWithNoSources() {
        let preferences = InMemoryClientPreferences()
        let bad = AIAccessSettings(isEnabled: true, allowedSources: [])
        XCTAssertFalse(AIAccessStore.save(bad, to: preferences))
        XCTAssertEqual(AIAccessStore.load(from: preferences), .initial, "拒绝保存时不许留下半截状态")
    }

    func testStoreRoundTrips() {
        let preferences = InMemoryClientPreferences()
        let settings = AIAccessSettings(isEnabled: true, allowedSources: [mac, work])
        XCTAssertTrue(AIAccessStore.save(settings, to: preferences))
        XCTAssertEqual(AIAccessStore.load(from: preferences), settings)
    }

    func testCorruptStoredStateLoadsAsDisabled() {
        let preferences = InMemoryClientPreferences(values: [
            AIAccessStore.enabledKey: true,
            AIAccessStore.sourcesKey: [String](),
        ])
        XCTAssertEqual(AIAccessStore.load(from: preferences), .initial)
    }

    func testPruneDropsSourcesThatNoLongerExist() {
        let settings = AIAccessSettings(isEnabled: true, allowedSources: [mac, home])
        let pruned = settings.pruned(against: [mac, work])
        XCTAssertEqual(pruned.allowedSources, [mac])
        XCTAssertTrue(pruned.isEnabled, "还剩一个授权来源，开关不受影响")

        let emptied = AIAccessSettings(isEnabled: true, allowedSources: [home]).pruned(against: [mac])
        XCTAssertTrue(emptied.allowedSources.isEmpty)
        XCTAssertFalse(emptied.isEnabled, "最后一个授权来源被删 → 自动关闭，不许留「开着但零来源」")
        XCTAssertEqual(emptied, .initial, "剔空之后应回到全新安装的取值")
    }

    func testDeletingLastAuthorizedSourceTurnsAIOffAndPersistsOnce() {
        let preferences = CountingClientPreferences()
        let authorized = AIAccessSettings(isEnabled: true, allowedSources: [mac])
        XCTAssertTrue(AIAccessStore.save(authorized, to: preferences))

        let afterDeletion = authorized.pruned(against: [home])
        XCTAssertFalse(afterDeletion.isEnabled)
        XCTAssertTrue(afterDeletion.allowedSources.isEmpty)

        preferences.resetWrites()
        XCTAssertTrue(AIAccessStore.save(afterDeletion, to: preferences),
                      "关闭态必须可保存——否则矛盾状态会一直留在磁盘上")
        XCTAssertEqual(preferences.writeCount, 2,
                       "enabled 与 sources 必须同一次写完：分开写会留下「关着但还勾着已删来源」的中间态")
        XCTAssertEqual(preferences.object(forKey: AIAccessStore.enabledKey) as? Bool, false,
                       "磁盘上的 enabled 必须是 false")
        XCTAssertEqual(AIAccessStore.load(from: preferences).isEnabled, false,
                       "重启后读出来也必须是关")
        XCTAssertEqual(afterDeletion.decision(requested: nil, existing: [home]),
                       .deny(code: .mcpDisabled, message: PermissionPolicy.switchOffMessage),
                       "自动关闭之后，判定必须回到 mcp_disabled，而不是 source_denied")
    }

    func testEnabledWithZeroSourcesCannotReachDiskByAnyRoute() {
        let preferences = CountingClientPreferences()
        XCTAssertFalse(AIAccessStore.save(AIAccessSettings(isEnabled: true, allowedSources: []),
                                          to: preferences))
        XCTAssertEqual(preferences.writeCount, 0, "被拒绝的保存不许写任何键")
        XCTAssertNil(preferences.object(forKey: AIAccessStore.enabledKey))
    }
}

final class PermissionPolicyPurityTests: XCTestCase {

    private func coreSource(_ name: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("Sources/FlashFindCore/\(name)"),
                          encoding: .utf8)
    }

    func testPolicyKnowsNothingAboutStorageOrMCP() throws {
        let code = codeOnly(try coreSource("PermissionPolicy.swift"))
        let forbidden = ["UserDefaults", "ClientPreferences", "FileManager", "Keychain",
                         "SecretStore", "import AppKit", "MCP", "URLSession", "NASSourceConfig"]
        for token in forbidden {
            XCTAssertFalse(code.contains(token), "PermissionPolicy 不许碰 \(token)——它只能依赖入参")
        }
        XCTAssertTrue(code.contains("enum PermissionPolicy"), "判定入口还在不在？")
        XCTAssertTrue(code.contains("static func decision"), "签名被改了？")
    }

    func testCodeOnlyActuallyStripsComments() throws {
        let code = codeOnly(try coreSource("PermissionPolicy.swift"))
        XCTAssertGreaterThan(code.count, 200, "剥离注释后不该只剩这么点内容")
        XCTAssertTrue(code.contains("mcp_disabled") || code.contains("mcpDisabled"))
    }
}

final class AIAccessSettingsSurfaceTests: XCTestCase {

    private func appSource(_ name: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("Sources/FlashFind2App/\(name)"),
                          encoding: .utf8)
    }

    func testSettingsSectionExistsWithStableIdentifiers() throws {
        let source = try appSource("SettingsView.swift")
        XCTAssertTrue(source.contains("允许 AI 使用闪寻"))

        for id in ["ai-access-enabled", "ai-access-save", "ai-access-revert"] {
            XCTAssertTrue(source.contains(id), "设置页缺少 \(id)")
        }
    }

    func testToggleBindsToDraftNotToSavedValue() throws {
        let source = try appSource("SettingsView.swift")
        XCTAssertTrue(source.contains("model.aiAccess.draft.isEnabled"), "开关读的不是草稿")
        XCTAssertFalse(source.contains("model.aiAccess.saved"), "界面不许直接读写已保存值——那是判定用的")
    }

    func testSavePassesExistingSourceIDs() throws {
        let source = try appSource("SettingsView.swift")
        XCTAssertTrue(source.contains("model.aiAccess.save(existing:"))
    }

    func testControllerIsLoadedAtStartup() throws {
        let source = try appSource("AppModel.swift")
        XCTAssertTrue(source.contains("aiAccess.load()"), "AppModel 没在启动时读 AI 访问设置")

        XCTAssertTrue(source.contains("changeForwarder?.forward(aiAccess)"),
                      "AI 访问控制器必须接进统一的变更汇流，否则界面不会跟着刷新")
    }

    func testRemovingSourceForgetsItsAuthorization() throws {
        let source = try appSource("AppModel+Wizard.swift")
        XCTAssertTrue(source.contains("aiAccess.forgetSources(notExisting:"),
                      "删来源时没清授权：list_sources 会一直报一个搜不到的来源")
    }

    func testTheLocalSwitchGatesJudgementWithoutPruningTheAuthorization() throws {
        let model = codeOnly(try appSource("AppModel+AIAccess.swift"))
        XCTAssertTrue(model.contains("var aiAccessUsableCandidates"),
                      "没有「可用候选」这个类型，判权与授权就会共用一份")
        XCTAssertTrue(model.contains("candidate.id != SearchSource.local.id || localEnabled"),
                      "过滤规则不在这个函数里——那它就不叫 usable")

        let authority = codeOnly(try appSource("MCPAuthority.swift"))
        XCTAssertTrue(authority.contains("model.aiAccessUsableCandidates.map"),
                      "App 的判权来源必须过全局开关，否则关掉的本机还在被搜")
        XCTAssertFalse(authority.contains("model.aiAccessCandidates.map"),
                       "判权不许直接用完整宇宙")

        let wizard = codeOnly(try appSource("AppModel+Wizard.swift"))
        XCTAssertTrue(wizard.contains("forgetSources(notExisting: aiAccessExistingSourceIDs)"),
                      "清理残留授权必须用完整宇宙，否则关一次本机就永久丢掉授权")

        let settings = codeOnly(try appSource("SettingsView.swift"))
        XCTAssertTrue(settings.contains("model.aiAccess.save(existing: model.aiAccessExistingSourceIDs)"),
                      "保存时的 prune 也必须用完整宇宙")

        let controller = codeOnly(try appSource("AIAccessController.swift"))
        XCTAssertFalse(controller.contains("aiAccessUsableCandidates"),
                       "prune 路径不许碰可用集合——那是 latent authorization 的生死线")
    }

    func testTheAISectionMovedOutOfTheAdvancedPane() throws {
        let settings = codeOnly(try appSource("SettingsView.swift"))

        guard let advanced = braceBlock(after: "private var advancedForm: some View", in: settings) else {
            return XCTFail("缺少 advancedForm")
        }
        for id in ["ai-access-enabled", "ai-access-save", "ai-helper-status", "ai-history-clear",
                   "ai-prompt-text", "ai-prompt-copy"] {
            XCTAssertFalse(advanced.contains(id),
                           "「高级」页里还留着 \(id)：AI 段已搬去独立页，这里不许再有一份")
        }

        guard let ai = braceBlock(after: "private var aiForm: some View", in: settings) else {
            return XCTFail("缺少 AI 页 aiForm")
        }
        for id in ["ai-access-enabled", "ai-access-save", "ai-access-revert",
                   "ai-helper-status", "ai-history-title", "ai-history-clear",
                   "ai-prompt-text", "ai-prompt-copy",
                   "ai-prompt-save-first"] {
            XCTAssertTrue(ai.contains(id), "AI 页缺少 \(id)")
        }

        XCTAssertFalse(ai.contains("ai-prompt-other-clients"),
                       "「换个客户端？」已下线，不该再出现")

        XCTAssertTrue(ai.contains("confirmingHistoryClear = true"),
                      "「清空历史」没有先弹确认——它是这个页面里唯一会删东西的按钮")
        XCTAssertTrue(ai.contains(".alert(AIHistoryText.clearTitle"),
                      "确认框不见了")
        XCTAssertTrue(settings.contains("case .ai: aiForm"),
                      "一级导航里没有 AI 页这条分支——那 aiForm 永远走不到")
    }

    func testThePromptWaitsForTheSavedGrant() throws {
        let settings = codeOnly(try appSource("SettingsView.swift"))
        guard let ai = braceBlock(after: "private var aiForm: some View", in: settings) else {
            return XCTFail("缺少 AI 页 aiForm")
        }
        XCTAssertTrue(ai.contains("if model.isAIAccessGranted"),
                      "提示词前面没有「已保存且已开启」这道闸")

        guard let gate = ai.range(of: "if model.isAIAccessGranted"),
              let prompt = ai.range(of: "Text(integration.text)") else {
            return XCTFail("AI 页里找不到闸或提示词")
        }
        XCTAssertLessThan(gate.lowerBound, prompt.lowerBound,
                          "提示词出现在闸之前——那等于没设防")

        XCTAssertTrue(ai.contains("MCPIntegrationText.saveFirst"),
                      "开了但没保存时，这一段什么都不说")
    }

    func testCopyTakesTheTextThatIsOnScreen() throws {
        let settings = codeOnly(try appSource("SettingsView.swift"))
        guard let ai = braceBlock(after: "private var aiForm: some View", in: settings) else {
            return XCTFail("缺少 AI 页 aiForm")
        }
        XCTAssertTrue(ai.contains("Text(integration.text)"), "屏幕上显示的不是那一段")
        XCTAssertTrue(ai.contains("copyPrompt(integration.text)"),
                      "复制按钮没有把界面上那一段交给剪贴板")
    }

    func testTheGrantGateReadsTheSavedValue() throws {
        let model = codeOnly(try appSource("AppModel+AIAccess.swift"))
        XCTAssertTrue(model.contains("var isAIAccessGranted: Bool { aiAccess.saved.isEnabled }"),
                      "闸读的不是已保存值——拨开开关还没保存，AI 页就已经在发接入说明")
    }

    func testTheAuthorityIsInjectedBeforeItStarts() throws {
        let app = codeOnly(try appSource("FlashFind2App.swift"))
        guard let injected = app.range(of: "model.mcpAuthority = mcpAuthority"),
              let started = app.range(of: "mcpAuthority.start(model: model)") else {
            return XCTFail("App 入口没把权威端注入模型，或没启动它")
        }
        XCTAssertLessThan(injected.lowerBound, started.lowerBound,
                          "先启动再注入：设置页会一直显示「未启动」")
    }

    func testTheHistoryRowReadsTheSavedSwitchAndTheRealCount() throws {
        let settings = codeOnly(try appSource("SettingsView.swift"))
        XCTAssertTrue(settings.contains("model.aiHistorySummary"),
                      "设置页没接上历史摘要，那一行只能是死值")
        XCTAssertTrue(settings.contains("model.clearAIHistory()"),
                      "「清空历史」按钮没接上真正的清理动作")

        let model = codeOnly(try appSource("AppModel+AIAccess.swift"))
        XCTAssertTrue(model.contains("aiAccess.saved.isEnabled"),
                      "历史行必须读已保存的开关，不能读草稿")
        XCTAssertTrue(model.contains("mcpAuthority?.historyEventCount()"),
                      "条数要来自历史库，不许估算")
    }

    private func braceBlock(after marker: String, in text: String) -> String? {
        guard let markerRange = text.range(of: marker),
              let open = text.range(of: "{", range: markerRange.upperBound..<text.endIndex) else { return nil }
        var depth = 0
        var index = open.lowerBound
        while index < text.endIndex {
            switch text[index] {
            case "{": depth += 1
            case "}":
                depth -= 1
                if depth == 0 { return String(text[open.lowerBound...index]) }
            default: break
            }
            index = text.index(after: index)
        }
        return nil
    }

    func testForgettingSourcesWritesExactlyOnce() throws {
        let source = try appSource("AIAccessController.swift")
        let body = try functionBody(named: "forgetSources", in: source)
        let writes = body.components(separatedBy: "AIAccessStore.save(").count - 1
        XCTAssertEqual(writes, 1, "删来源后的落盘必须一次写完（enabled 与 sources 同一次）")
        XCTAssertTrue(body.contains(".pruned(against:"),
                      "忘记来源必须先按现存来源收敛——剔空即自动关闭的不变量在 pruned 里")
    }

    private func functionBody(named name: String, in source: String) throws -> String {
        guard let start = source.range(of: "func \(name)(") else {
            XCTFail("源码里找不到函数 \(name)")
            return ""
        }
        let rest = source[start.upperBound...]
        let body = rest.range(of: "\n    func ").map { String(rest[..<$0.lowerBound]) } ?? String(rest)
        XCTAssertFalse(body.isEmpty, "函数 \(name) 切出来是空的，切块逻辑坏了")
        return body
    }
}
