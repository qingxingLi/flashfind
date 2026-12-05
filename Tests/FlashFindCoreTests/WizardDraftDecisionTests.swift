import XCTest
@testable import FlashFindCore

final class WizardDraftDecisionTests: XCTestCase {

    func testAdoptNeedsAllFourConditions() {
        func adopt(generation: Int = 3, current: Int = 3, selected: String? = "a",
                   source: String = "a", registered: Bool = true, ready: Bool = true) -> Bool {
            WizardDraftDecision.mayAdoptLiveSession(generation: generation, currentGeneration: current,
                                                    selectedSourceID: selected, sourceID: source,
                                                    liveStillRegistered: registered, liveReady: ready)
        }
        XCTAssertTrue(adopt())
        XCTAssertFalse(adopt(current: 4), "用户取消/切走后代次已变，旧回调不许再借用")
        XCTAssertFalse(adopt(selected: "b"), "界面已经切到别的来源")
        XCTAssertFalse(adopt(source: "b"), "发起等待的是另一台")
        XCTAssertFalse(adopt(registered: false), "管理器里那个实例已经被换掉")
        XCTAssertFalse(adopt(ready: false), "★ 等收尾期间掉线了：不许把草稿标成已连接")
    }

    func testCommitNeedsFreshGenerationAndUnchangedDraft() {
        XCTAssertTrue(WizardDraftDecision.mayCommit(generation: 2, currentGeneration: 2,
                                                    draftStillMatchesCommitted: true))
        XCTAssertFalse(WizardDraftDecision.mayCommit(generation: 2, currentGeneration: 3,
                                                     draftStillMatchesCommitted: true),
                       "这一轮草稿已作废")
        XCTAssertFalse(WizardDraftDecision.mayCommit(generation: 2, currentGeneration: 2,
                                                     draftStillMatchesCommitted: false),
                       "★ 往返期间草稿被改过：两份都不是用户确认过的组合")
    }

    func testOnlyTheOriginatingRoundCanReleaseSettling() {
        XCTAssertTrue(WizardDraftDecision.shouldReleaseSettling(generation: 5, currentGeneration: 5))
        XCTAssertFalse(WizardDraftDecision.shouldReleaseSettling(generation: 5, currentGeneration: 6),
                       "旧回调清掉新那轮的忙碌，会让新轮在没就绪时被当成已就绪")
    }

    func testCancelInvalidatesAdoptCommitAndSettling() {
        XCTAssertFalse(WizardDraftDecision.mayAdoptLiveSession(
            generation: 3, currentGeneration: 4,
            selectedSourceID: "a", sourceID: "a", liveStillRegistered: true, liveReady: true),
            "取消后旧回调不许再借用活会话")
        XCTAssertFalse(WizardDraftDecision.mayCommit(
            generation: 3, currentGeneration: 4, draftStillMatchesCommitted: true),
            "取消后旧提交不许再落盘")
        XCTAssertFalse(WizardDraftDecision.shouldReleaseSettling(generation: 3, currentGeneration: 4),
                       "取消后旧回调不许解除新一轮的忙碌")
    }
}
