import Combine
import XCTest
@testable import FlashFindCore

@MainActor
final class ChangeForwarderTests: XCTestCase {

    private final class Counter: ObservableObject {
        @Published var value = 0
    }

    func testMutationOfForwardedSourceFiresTheSink() {
        let forwarder = ChangeForwarder { }
        var fired = 0
        let forwarderWithCounter = ChangeForwarder { fired += 1 }
        forwarder.forward(Counter())
        let source = Counter()
        forwarderWithCounter.forward(source)
        XCTAssertEqual(fired, 0, "还没改动时不该触发")
        source.value += 1
        XCTAssertEqual(fired, 1, "★ 被接管的对象一改，AppModel 的 objectWillChange 必须被叫醒")
    }

    func testEveryForwardedSourceIsWiredIndependently() {
        var fired = 0
        let forwarder = ChangeForwarder { fired += 1 }
        let a = Counter(), b = Counter()
        forwarder.forward(a)
        forwarder.forward(b)
        XCTAssertEqual(forwarder.forwardedCount, 2)
        a.value += 1
        b.value += 1
        XCTAssertEqual(fired, 2, "两个来源各触发一次，不许互相覆盖（一个 sink 属性只记最后一个）")
    }
}
