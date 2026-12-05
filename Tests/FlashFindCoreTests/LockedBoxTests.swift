import XCTest
@testable import FlashFindCore

final class LockedBoxTests: XCTestCase {

    func testSnapshotRoundTrip() {
        let box = LockedBox(0)
        XCTAssertEqual(box.snapshot, 0)
        box.snapshot = 7
        XCTAssertEqual(box.snapshot, 7)
    }

    func testUpdateIsReadModifyWriteInOneLock() {
        let box = LockedBox(0)
        box.update { $0 += 1 }
        XCTAssertEqual(box.snapshot, 1)
        let old = box.update { value -> Int in
            let previous = value
            value = 42
            return previous
        }
        XCTAssertEqual(old, 1)
        XCTAssertEqual(box.snapshot, 42)
    }

    func testConcurrentUpdatesDoNotLoseIncrements() async {
        let box = LockedBox(0)
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<100 {
                group.addTask { box.update { $0 += 1 } }
            }
        }
        XCTAssertEqual(box.snapshot, 100)
    }

    func testReachabilityCacheExpiresAfterTTL() {
        let cache = ReachabilityCacheBox()
        let now = Date()
        XCTAssertNil(cache.reachable(host: "nas.example.com", now: now))
        cache.store(host: "nas.example.com", reachable: true, now: now)
        XCTAssertEqual(cache.reachable(host: "nas.example.com", now: now), true)
        XCTAssertNil(cache.reachable(host: "nas.example.com", now: now.addingTimeInterval(61)),
                     "超过 60 秒必须重新探活，不能一直吃旧结果")
        XCTAssertNil(cache.reachable(host: "other.example.com", now: now),
                     "换了主机不能复用上一台的结果")
    }
}
