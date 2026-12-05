import XCTest
@testable import FlashFindCore

final class TrialPresencePollerTests: XCTestCase {
    private var scheduled: [(interval: TimeInterval, work: () -> Void)] = []
    private var running = false
    private var changes: [Bool] = []

    private func makePoller() -> TrialPresencePoller {
        TrialPresencePoller(sample: { [unowned self] in self.running },
                            schedule: { [unowned self] interval, work in
                                self.scheduled.append((interval, work))
                            },
                            onChange: { [unowned self] in self.changes.append($0) })
    }

    func testStartSamplesImmediatelyThenPollsAtInterval() {
        let poller = makePoller()
        poller.start()
        XCTAssertEqual(changes, [false], "启动时没有试用包，正式版先注册")
        XCTAssertEqual(scheduled.map { $0.interval },
                       [TrialPresencePoller.defaultInterval],
                       "启动后按默认间隔排下一轮")

        running = true
        scheduled[0].work()
        XCTAssertEqual(changes, [false, true], "轮询发现试用包出现后让键")
        XCTAssertEqual(scheduled.count, 2, "采样后继续排下一轮")

        running = false
        scheduled[1].work()
        XCTAssertEqual(changes, [false, true, false], "轮询发现试用包消失后恢复快捷键")
    }

    func testPollingDoesNotNotifyWhenValueUnchanged() {
        let poller = makePoller()
        poller.start()

        scheduled[0].work()
        scheduled[1].work()
        XCTAssertEqual(changes, [false], "采样值不变就不重复刷新")
        XCTAssertEqual(scheduled.count, 3, "轮询本身继续")
    }

    func testStartIsIdempotent() {
        let poller = makePoller()
        poller.start()
        poller.start()
        XCTAssertEqual(scheduled.count, 1, "重复 start 不会叠加轮询")
        XCTAssertEqual(changes, [false])
    }

    func testStopEndsPolling() {
        let poller = makePoller()
        poller.start()
        poller.stop()

        running = true
        scheduled[0].work()
        XCTAssertEqual(changes, [false], "停止后已排程的回调不再采样")
        XCTAssertEqual(scheduled.count, 1, "停止后不再排下一轮")
    }
}
