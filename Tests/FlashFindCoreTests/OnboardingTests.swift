import XCTest
import Foundation
@testable import FlashFindCore

final class OnboardingTests: XCTestCase {

    func testStepsAreSevenAndInOrder() {
        XCTAssertEqual(OnboardingStep.count, 7)
        XCTAssertEqual(OnboardingStep.allCases.map(\.shortTitle),
                       ["欢迎", "快捷键", "上手导览", "权限", "本地搜索", "网络存储", "完成"])
        XCTAssertEqual(OnboardingStep.allCases.map(\.rawValue), Array(0...6))
    }

    func testStepChainIsClosedAtBothEnds() {
        XCTAssertNil(OnboardingStep.welcome.previous)
        XCTAssertNil(OnboardingStep.finish.next)
        for step in OnboardingStep.allCases.dropLast() {
            XCTAssertEqual(step.next?.previous, step, "\(step.shortTitle) 的下一步接不回自己")
        }
        XCTAssertEqual(OnboardingStep.allCases.compactMap(\.next).count, 6)
    }

    func testEveryStepIsPresentable() {
        let shortTitles = OnboardingStep.allCases.map(\.shortTitle)
        XCTAssertEqual(Set(shortTitles).count, shortTitles.count, "短名重复会让「还剩…」读不通")
        XCTAssertFalse(OnboardingStep.allCases.contains { $0.title.isEmpty || $0.symbol.isEmpty })
    }

    func testEveryStepExceptFinishCanBeSkipped() {
        XCTAssertEqual(OnboardingStep.allCases.filter { !$0.canSkip }, [.finish])
    }

    private func source(host: String = "192.0.2.96", username: String = "nasuser",
                        scopes: [String] = ["/示例共享文件夹", "/项目资料"],
                        name: String = "公司 NAS") -> NASSourceConfig {
        NASSourceConfig(name: name, vendor: .synology, host: host, port: 5001,
                        username: username, scopes: scopes)
    }

    private func state(shortcutAvailable: Bool = true,
                       fda: Bool = false,
                       localEnabled: Bool = true,
                       mode: LocalSearchMode = .spotlight,
                       folderCount: Int = 0,
                       sources: [NASSourceConfig] = []) -> OnboardingState {
        OnboardingState.make(shortcutAvailable: shortcutAvailable, shortcutName: "⌥ Space",
                             fullDiskAccessGranted: fda, localEnabled: localEnabled,
                             localMode: mode, localFolderCount: folderCount, sources: sources)
    }

    func testWholeMacCountsAsConfigured() {
        XCTAssertTrue(state().localSearchConfigured)
    }

    func testFolderModeNeedsAtLeastOneFolder() {
        XCTAssertFalse(state(mode: .selectedFolders, folderCount: 0).localSearchConfigured)
        XCTAssertTrue(state(mode: .selectedFolders, folderCount: 2).localSearchConfigured)
    }

    func testDisabledLocalSearchIsNotConfigured() {
        XCTAssertFalse(state(localEnabled: false).localSearchConfigured)
    }

    func testSourceCountsWhenConfiguredEvenIfNotConnected() {
        let configured = state(sources: [source()])
        XCTAssertEqual(configured.networkSourceNames, ["公司 NAS"])

        XCTAssertEqual(configured.networkLocations, ["示例共享文件夹", "项目资料"])
    }

    func testIncompleteSourceDoesNotCount() {
        XCTAssertTrue(state(sources: [source(host: "")]).networkSourceNames.isEmpty)
        XCTAssertTrue(state(sources: [source(username: "")]).networkSourceNames.isEmpty)
    }

    func testSourceWithoutScopesDoesNotCount() {
        XCTAssertTrue(state(sources: [source(scopes: [])]).networkSourceNames.isEmpty)
    }

    func testStepSatisfactionComesFromConfiguration() {
        let nothing = state(shortcutAvailable: false)
        XCTAssertFalse(OnboardingProgress.isSatisfied(.shortcut, in: nothing))
        XCTAssertFalse(OnboardingProgress.isSatisfied(.permissions, in: nothing))
        XCTAssertFalse(OnboardingProgress.isSatisfied(.network, in: nothing))
        XCTAssertTrue(OnboardingProgress.isSatisfied(.welcome, in: nothing), "欢迎页没有可达成的内容")

        let everything = state(fda: true, sources: [source()])
        for step in OnboardingStep.allCases {
            XCTAssertTrue(OnboardingProgress.isSatisfied(step, in: everything),
                          "\(step.shortTitle) 在配置齐全时应显示已完成")
        }
    }

    func testUnfinishedComesFromConfiguration() {

        let partial = state(shortcutAvailable: true, fda: false, mode: .selectedFolders, folderCount: 0)
        XCTAssertEqual(OnboardingProgress.unfinished(partial), [.permissions, .localScope, .network])
        XCTAssertEqual(OnboardingProgress.unfinishedDescription(partial),
                       "上次还没做完：权限、本地搜索、网络存储")

        XCTAssertEqual(OnboardingProgress.unfinished(state(shortcutAvailable: true)),
                       [.permissions, .network])
    }

    func testNoUnfinishedDescriptionWhenEverythingIsDone() {
        XCTAssertNil(OnboardingProgress.unfinishedDescription(state(fda: true, sources: [source()])))
        XCTAssertTrue(OnboardingProgress.unfinished(state(fda: true, sources: [source()])).isEmpty)
    }

    func testSummaryHasFourRowsInAFixedOrder() {
        let lines = OnboardingProgress.summary(state(fda: true, sources: [source()]))
        XCTAssertEqual(lines.map(\.title), ["快捷键", "本地搜索", "权限", "网络存储"])
        XCTAssertTrue(lines.allSatisfy(\.done))
        XCTAssertEqual(lines[1].value, "这台 Mac")
        XCTAssertEqual(lines[2].value, "已开启")
        XCTAssertEqual(lines[3].value, "公司 NAS")
        XCTAssertEqual(lines[3].detail, "搜索位置：示例共享文件夹、项目资料")
    }

    func testMissingNetworkSourceIsNotAnError() {
        let lines = OnboardingProgress.summary(state())
        let network = lines.first { $0.title == "网络存储" }
        XCTAssertEqual(network?.value, "尚未添加")
        XCTAssertEqual(network?.detail, "以后可以在设置里添加")
        XCTAssertEqual(network?.done, false)
        XCTAssertEqual(lines.first { $0.title == "权限" }?.value, "稍后开启")
    }

    func testSummaryTruncatesLongLocationLists() {
        let many = state(sources: [source(scopes: ["/a", "/b", "/c", "/d", "/e"])])
        let detail = OnboardingProgress.summary(many).first { $0.title == "网络存储" }?.detail
        XCTAssertEqual(detail, "搜索位置：a、b、c、…")
    }

    private func store() -> (OnboardingStore, InMemoryClientPreferences) {
        let preferences = InMemoryClientPreferences()
        return (OnboardingStore(preferences: preferences), preferences)
    }

    func testFreshInstallPresentsOnboarding() {
        let (store, _) = store()
        XCTAssertTrue(store.shouldAutoPresent)
        XCTAssertFalse(store.completed)
        XCTAssertNil(store.lastStep)
        XCTAssertNil(store.resumePrompt, "一次都没开始过时不该问「继续完成」")
    }

    func testClosingMidFlowRemembersTheStep() {
        let (store, _) = store()
        store.rememberStep(.permissions)
        XCTAssertEqual(store.lastStep, .permissions)
        XCTAssertFalse(store.completed, "只是关了个窗口，不能算走完")
        XCTAssertTrue(store.shouldAutoPresent)
        XCTAssertEqual(store.resumePrompt, "继续完成闪寻设置？")

        store.rememberStep(.welcome)
        XCTAssertNil(store.lastStep)
        XCTAssertNil(store.resumePrompt)
    }

    func testStoppingAtFinishStillAsksToContinue() {
        let (store, _) = store()
        store.rememberStep(.finish)
        XCTAssertEqual(store.lastStep, .finish)
        XCTAssertEqual(store.resumePrompt, "继续完成闪寻设置？")
        XCTAssertEqual(OnboardingProgress.resumeDetail(state(fda: true, sources: [source()]),
                                                      lastStep: .finish),
                       "上次看完了设置汇总，还没点「完成」。")
    }

    func testCompletedRunNeverPresentsAgain() {
        let (store, _) = store()
        store.rememberStep(.network)
        store.markCompleted()
        XCTAssertTrue(store.completed)
        XCTAssertFalse(store.shouldAutoPresent, "引导只自动出现一次")
        XCTAssertNil(store.lastStep)
        XCTAssertNil(store.resumePrompt)
    }

    func testRerunKeepsEveryExistingSetting() {
        let preferences = InMemoryClientPreferences(values: [
            "ff2.localEnabled": true,
            "ff2.localSearchMode": LocalSearchMode.selectedFolders.rawValue,
            "ff2.localFolders": ["/Users/someone/Documents"],
            OnboardingStore.Key.completed: true,
            "ff2.globalShortcut.v1": Data([0x01, 0x02])
        ])
        let store = OnboardingStore(preferences: preferences)
        store.rerun()

        XCTAssertFalse(store.completed, "重新运行＝再看一遍")
        XCTAssertTrue(store.shouldAutoPresent)
        XCTAssertNil(store.lastStep)
        XCTAssertEqual(preferences.object(forKey: "ff2.localEnabled") as? Bool, true)
        XCTAssertEqual(preferences.object(forKey: "ff2.localSearchMode") as? String,
                       LocalSearchMode.selectedFolders.rawValue)
        XCTAssertEqual(preferences.object(forKey: "ff2.localFolders") as? [String],
                       ["/Users/someone/Documents"])
        XCTAssertNotNil(preferences.object(forKey: "ff2.globalShortcut.v1"),
                        "快捷键不能因为重跑引导就丢")
    }

    func testCompletedDefaultsToFalseAndIsStoredAsBool() {
        let (store, preferences) = store()
        XCTAssertFalse(store.completed)
        store.markCompleted()
        XCTAssertEqual(preferences.object(forKey: OnboardingStore.Key.completed) as? Bool, true)
    }

    func testTrialOnboardingCompletionSurvivesRelaunchWhileOtherPreferencesStayInMemory() {
        let suite = "com.flashfind.tests.onboarding.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }

        let first = PartlyPersistentClientPreferences(memoryValues: ["ff2.localEnabled": true],
                                                      suiteName: suite,
                                                      persistentKeyPrefixes: [OnboardingStore.Key.prefix])
        let firstStore = OnboardingStore(preferences: first)
        XCTAssertTrue(firstStore.shouldAutoPresent)
        firstStore.rememberStep(.finish)
        firstStore.markCompleted()
        UserDefaults(suiteName: suite)?.synchronize()

        let relaunched = PartlyPersistentClientPreferences(
            suiteName: suite,
            persistentKeyPrefixes: [OnboardingStore.Key.prefix])
        let relaunchedStore = OnboardingStore(preferences: relaunched)
        XCTAssertTrue(relaunchedStore.completed, "试用包重开后不能又被当成首次安装")
        XCTAssertFalse(relaunchedStore.shouldAutoPresent)
        XCTAssertNil(relaunchedStore.lastStep)
        XCTAssertNil(relaunched.object(forKey: "ff2.localEnabled"),
                     "除引导外的试用偏好仍应留在内存，不写盘")
    }

    func testTrialMidFlowStepSurvivesRelaunch() {
        let suite = "com.flashfind.tests.onboarding.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }

        let first = PartlyPersistentClientPreferences(suiteName: suite,
                                                      persistentKeyPrefixes: [OnboardingStore.Key.prefix])
        OnboardingStore(preferences: first).rememberStep(.permissions)
        UserDefaults(suiteName: suite)?.synchronize()

        let relaunched = OnboardingStore(preferences: PartlyPersistentClientPreferences(
            suiteName: suite,
            persistentKeyPrefixes: [OnboardingStore.Key.prefix]))
        XCTAssertEqual(relaunched.lastStep, .permissions, "未完成时重开应能续跑，而不是从头再来")
        XCTAssertFalse(relaunched.completed)
        XCTAssertEqual(relaunched.resumePrompt, "继续完成闪寻设置？")
    }

    func testShortcutConflictMessageIsWrittenForNewUsers() {
        XCTAssertTrue(OnboardingShortcutText.conflict.contains("已被其他功能使用"))
        XCTAssertFalse(OnboardingShortcutText.conflict.contains("("), "不许把 OSStatus 摆在新用户面前")
        XCTAssertFalse(OnboardingShortcutText.conflict.contains("注册"))
    }

    func testSearchHintsShowExactlyOnce() {
        let preferences = InMemoryClientPreferences()
        XCTAssertTrue(SearchHintGuide.shouldShow(preferences: preferences))
        SearchHintGuide.markShown(preferences: preferences)
        XCTAssertFalse(SearchHintGuide.shouldShow(preferences: preferences))
        SearchHintGuide.markShown(preferences: preferences)
        XCTAssertFalse(SearchHintGuide.shouldShow(preferences: preferences), "重复标记不该翻回来")
    }

    func testSearchHintLinesMatchRealBindings() {
        XCTAssertEqual(SearchHintGuide.lines,
                       ["↑ ↓ 选择", "Space 预览", "Return 打开", "⌘ Return 在 Finder 中显示"])
    }

    func testLocalScopeChoiceMapsToTheTwoStoredFacts() {
        XCTAssertEqual(LocalScopeChoice.resolve(localEnabled: false, mode: .spotlight), .off)
        XCTAssertEqual(LocalScopeChoice.resolve(localEnabled: false, mode: .selectedFolders), .off)
        XCTAssertEqual(LocalScopeChoice.resolve(localEnabled: true, mode: .spotlight), .wholeMac)
        XCTAssertEqual(LocalScopeChoice.resolve(localEnabled: true, mode: .selectedFolders), .selectedFolders)

        XCTAssertTrue(LocalScopeChoice.wholeMac.enabled)
        XCTAssertTrue(LocalScopeChoice.selectedFolders.enabled)
        XCTAssertFalse(LocalScopeChoice.off.enabled)
        XCTAssertEqual(LocalScopeChoice.wholeMac.mode, .spotlight)
        XCTAssertEqual(LocalScopeChoice.selectedFolders.mode, .selectedFolders)
        XCTAssertEqual(LocalScopeChoice.allCases.count, 3)
        XCTAssertEqual(Set(LocalScopeChoice.allCases.map(\.title)).count, 3)
    }
}
