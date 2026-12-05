import XCTest
@testable import FlashFindCore

final class NASReconnectPolicyTests: XCTestCase {
    private let policy = NASReconnectPolicy(cooldown: 10)
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testAllowsWhenNeverAttempted() {
        XCTAssertTrue(policy.mayAttempt(sessionClosed: false, hasReconnectHook: true,
                                        lastAttemptAt: nil, now: now))
    }

    func testRefusesAfterUserDisconnect() {
        XCTAssertFalse(policy.mayAttempt(sessionClosed: true, hasReconnectHook: true,
                                         lastAttemptAt: nil, now: now))
        XCTAssertFalse(policy.mayAttempt(sessionClosed: true, hasReconnectHook: true,
                                         lastAttemptAt: now.addingTimeInterval(-3600), now: now))
    }

    func testRefusesWithoutHook() {
        XCTAssertFalse(policy.mayAttempt(sessionClosed: false, hasReconnectHook: false,
                                         lastAttemptAt: nil, now: now))
    }

    func testCooldownWindow() {
        let last = now.addingTimeInterval(-3)
        XCTAssertFalse(policy.mayAttempt(sessionClosed: false, hasReconnectHook: true,
                                         lastAttemptAt: last, now: now),
                       "3 秒前刚试过，冷却 10 秒未到")
        let old = now.addingTimeInterval(-11)
        XCTAssertTrue(policy.mayAttempt(sessionClosed: false, hasReconnectHook: true,
                                        lastAttemptAt: old, now: now))
        XCTAssertTrue(policy.mayAttempt(sessionClosed: false, hasReconnectHook: true,
                                        lastAttemptAt: now.addingTimeInterval(-10), now: now),
                      "正好到冷却边界应当放行")
    }
}
