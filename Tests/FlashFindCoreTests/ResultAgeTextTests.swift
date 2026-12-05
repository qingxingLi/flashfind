import XCTest
@testable import FlashFindCore

final class ResultAgeTextTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func age(_ seconds: TimeInterval) -> String? {
        ResultAgeText.relative(modified: now.addingTimeInterval(-seconds), now: now)
    }

    func testUnknownModificationTimeRendersNothing() {
        XCTAssertNil(ResultAgeText.relative(modified: nil, now: now),
                     "设备没给时间就什么都不显示，不要「未知」占位")
    }

    func testJustNowBucket() {
        XCTAssertEqual(age(0), "刚刚")
        XCTAssertEqual(age(59), "刚刚")
        XCTAssertEqual(age(60), "1 分钟前", "60 秒就进分钟档，不能还留在「刚刚」")
    }

    func testMinutes() {
        XCTAssertEqual(age(60 * 5), "5 分钟前")
        XCTAssertEqual(age(3_599), "59 分钟前")
        XCTAssertEqual(age(3_600), "1 小时前")
    }

    func testHours() {
        XCTAssertEqual(age(3_600 * 5), "5 小时前")
        XCTAssertEqual(age(86_399), "23 小时前", "差 1 秒到 24 小时仍是小时档")
        XCTAssertEqual(age(86_400), "1 天前")
    }

    func testDays() {
        XCTAssertEqual(age(86_400 * 3), "3 天前")
        XCTAssertEqual(age(86_400 * 7 - 1), "6 天前")
    }

    func testOldFilesUseAbsoluteDate() {
        var components = DateComponents()
        components.year = 2026; components.month = 3; components.day = 8
        components.hour = 12; components.minute = 0
        components.timeZone = TimeZone(identifier: "UTC")
        let modified = try! XCTUnwrap(Calendar(identifier: .gregorian).date(from: components))
        let text = try! XCTUnwrap(ResultAgeText.relative(
            modified: modified, now: modified.addingTimeInterval(86_400 * 30)))
        XCTAssertEqual(text, "2026-03-08", "绝对日期用 yyyy-MM-dd")
    }

    func testFutureTimestampFallsBackToJustNow() {
        XCTAssertEqual(ResultAgeText.relative(modified: now.addingTimeInterval(30), now: now), "刚刚")
        XCTAssertEqual(ResultAgeText.relative(modified: now.addingTimeInterval(600), now: now), "刚刚")
    }
}
