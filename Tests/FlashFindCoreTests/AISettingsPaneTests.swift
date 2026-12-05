import XCTest
@testable import FlashFindCore

final class MCPHelperStatusTests: XCTestCase {

    func testListeningIsTheOnlyHealthyState() {
        XCTAssertTrue(MCPHelperStatus.running.isHealthy)
        XCTAssertFalse(MCPHelperStatus.notStarted.isHealthy)
        XCTAssertFalse(MCPHelperStatus.ownedByAnotherInstance.isHealthy)
        XCTAssertFalse(MCPHelperStatus.failed("port busy").isHealthy)
    }

    func testEveryStartResultHasItsOwnWords() {
        let all: [MCPHelperStatus] = [
            .running, .notStarted, .ownedByAnotherInstance, .failed("拒绝连接"),
        ]
        XCTAssertEqual(all.map(\.title),
                       ["正常运行", "未启动", "被另一份闪寻占用", "启动失败"])
        XCTAssertEqual(Set(all.map(\.detail)).count, all.count,
                       "四种状态的说明必须互不相同，否则用户分不出该修哪个")
        for status in all {
            XCTAssertFalse(status.detail.isEmpty, "\(status.title) 没有说明")
        }
    }

    func testTheOccupiedStateSaysAnotherInstanceOwnsIt() {
        XCTAssertTrue(MCPHelperStatus.ownedByAnotherInstance.detail.contains("另一份"))
    }

    func testAFailedStartCarriesTheReasonVerbatim() {
        let reason = "bind: Address already in use"
        XCTAssertTrue(MCPHelperStatus.failed(reason).detail.contains(reason))
    }

    func testNoStartResultIsNotStarted() {
        XCTAssertEqual(MCPHelperStatus(start: nil), .notStarted)
        XCTAssertEqual(MCPHelperStatus(start: .listening("/tmp/x.sock")), .running)
        XCTAssertEqual(MCPHelperStatus(start: .ownedByAnotherInstance), .ownedByAnotherInstance)
        XCTAssertEqual(MCPHelperStatus(start: .failed("x")), .failed("x"))
    }
}

final class AIHistorySummaryTests: XCTestCase {

    func testAMissingStoreIsUnavailableNotZero() {
        let broken = AIHistorySummary(isRecording: true, eventCount: nil)
        XCTAssertTrue(broken.isUnavailable)
        XCTAssertEqual(broken.title, "不可用")
        XCTAssertFalse(broken.canClear, "打不开的库不该给一个「清空」按钮")
        XCTAssertNotEqual(broken.title, AIHistorySummary(isRecording: true, eventCount: 0).title,
                          "「不可用」与「已开启」不能读成同一句")
    }

    func testRecordingAndStoppedSayDifferentThings() {
        let on = AIHistorySummary(isRecording: true, eventCount: 42)
        let off = AIHistorySummary(isRecording: false, eventCount: 42)
        XCTAssertEqual(on.title, "已开启")
        XCTAssertEqual(off.title, "已关闭")
        XCTAssertNotEqual(on.detail, off.detail)
        XCTAssertTrue(off.detail.contains("仍保留"), "关闭状态下没说清旧记录还在：\(off.detail)")
        XCTAssertTrue(on.detail.contains("42"), "记录中的说明要带上真实条数")
        XCTAssertTrue(off.detail.contains("42"), "关闭状态的说明也要带上真实条数")
    }

    func testEmptyHistoryCannotBeCleared() {
        XCTAssertFalse(AIHistorySummary(isRecording: true, eventCount: 0).canClear)
        XCTAssertTrue(AIHistorySummary(isRecording: true, eventCount: 1).canClear)
    }

    func testClearOutcomeKeepsSuccessApartFromFailure() {
        let outcomes: [AIHistoryClearOutcome] = [.cleared(12), .unavailable, .failed]
        XCTAssertEqual(Set(outcomes.map(String.init(describing:))).count, 3)
        if case .cleared(let count) = outcomes[0] {
            XCTAssertEqual(count, 12, "成功要说清删了多少条")
        } else {
            XCTFail("cleared 丢了条数")
        }
    }

    func testTheConfirmationPromisesTheFileIDsSurvive() {
        XCTAssertTrue(AIHistoryText.clearDetail.contains("不可恢复"))
        XCTAssertTrue(AIHistoryText.clearDetail.contains("文件编号"),
                      "确认框没说清「文件编号仍然有效」，用户会以为清历史等于让 AI 失忆")
        XCTAssertTrue(AIHistoryText.cleared(7).contains("7"))
    }
}
