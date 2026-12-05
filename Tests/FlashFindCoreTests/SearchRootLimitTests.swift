import XCTest
@testable import FlashFindCore

@MainActor
final class SearchRootLimitTests: XCTestCase {

    private final class RecordingBridge: MyNASBridgeTransport {
        private(set) var searchFields: [String: Any] = [:]
        private(set) var searchCallCount = 0

        func request(_ command: String, sourceID: String, queryID: String,
                     fields: [String: Any], event: (([String: Any]) -> Void)?) async throws -> [String: Any] {
            switch command {
            case "discover": return ["event": "capabilities"]
            case "login": return ["event": "authState", "state": "scopeReady", "isManager": false]
            case "selectScope": return ["event": "scopeState", "state": "scopeReady", "scopes": ["/照片", "/文档"]]
            case "search":
                searchCallCount += 1
                searchFields = fields
                event?(["event": "batch", "sourceID": sourceID, "queryID": queryID, "files": []])
                return ["resultState": "completed", "isComplete": true]
            default: return [:]
            }
        }
    }

    private func readyProvider(_ bridge: RecordingBridge) async throws -> NASSearchProvider {
        let subject = NASSearchProvider(
            bridge: bridge,
            config: NASSourceConfig(host: "192.0.2.96", port: 5001,
                                    username: "nasuser", scopes: ["/照片", "/文档"]),
            port: 5001)
        try await subject.login(account: "nasuser", password: "p")
        _ = try await subject.selectScopes(["/照片", "/文档"])
        XCTAssertTrue(subject.ready, "前置：应已就绪")
        return subject
    }


    func testRootLimitIsPushedToDevice() async throws {
        let bridge = RecordingBridge()
        let provider = try await readyProvider(bridge)
        await provider.search("报告", queryID: UUID(), owner: .ui,
                              rootLimit: SearchRootLimit(sourceID: provider.source.id, roots: ["/照片"])) { _ in }
        XCTAssertEqual(bridge.searchFields["roots"] as? [String], ["/照片"])
    }

    func testNoLimitMeansNoRootsField() async throws {
        let bridge = RecordingBridge()
        let provider = try await readyProvider(bridge)
        await provider.search("报告", queryID: UUID(), owner: .ui, rootLimit: nil) { _ in }
        XCTAssertNil(bridge.searchFields["roots"], "不限定时不该发 roots 字段")
    }

    func testLimitForAnotherSourceIsIgnored() async throws {
        let bridge = RecordingBridge()
        let provider = try await readyProvider(bridge)
        await provider.search("报告", queryID: UUID(), owner: .ui,
                              rootLimit: SearchRootLimit(sourceID: "someone-else", roots: ["/照片"])) { _ in }
        XCTAssertNil(bridge.searchFields["roots"])
    }


    func testUnauthorizedRootIsNotPushed() async throws {
        let bridge = RecordingBridge()
        let provider = try await readyProvider(bridge)
        await provider.search("报告", queryID: UUID(), owner: .ui,
                              rootLimit: SearchRootLimit(sourceID: provider.source.id, roots: ["/别人的目录"])) { _ in }
        XCTAssertNil(bridge.searchFields["roots"], "没授权的根不该下推")
    }

    func testAuthorizedRootIsPushedEvenWhenOthersAreNot() async throws {
        let bridge = RecordingBridge()
        let provider = try await readyProvider(bridge)
        await provider.search("报告", queryID: UUID(), owner: .ui,
                              rootLimit: SearchRootLimit(sourceID: provider.source.id,
                                                        roots: ["/照片", "/别人的目录"])) { _ in }
        XCTAssertEqual(bridge.searchFields["roots"] as? [String], ["/照片"],
                       "只该下推授权范围内的那个")
    }

    func testEmptyRootsMeansNoLimit() async throws {
        let bridge = RecordingBridge()
        let provider = try await readyProvider(bridge)
        await provider.search("报告", queryID: UUID(), owner: .ui,
                              rootLimit: SearchRootLimit(sourceID: provider.source.id, roots: [])) { _ in }
        XCTAssertNil(bridge.searchFields["roots"])
    }
}

@MainActor
final class SearchRootLimitPropagationTests: XCTestCase {

    private final class LimitRecordingProvider: SearchProvider {
        let source = SearchSource.nas(id: "nas-A", displayName: "NAS A")
        private(set) var receivedLimits: [SearchRootLimit?] = []

        func search(_ text: String, queryID: UUID, emit: @escaping @MainActor (ProviderEvent) -> Void) async {
            receivedLimits.append(nil)
            emit(ProviderEvent(queryID: queryID, sourceID: source.id, state: .completed))
        }

        func search(_ text: String, queryID: UUID, owner: SearchOwner,
                    rootLimit: SearchRootLimit?,
                    emit: @escaping @MainActor (ProviderEvent) -> Void) async {
            receivedLimits.append(rootLimit)
            emit(ProviderEvent(queryID: queryID, sourceID: source.id, state: .completed))
        }

        func cancel(queryID: UUID) {}
    }

    func testCoordinatorPassesRootLimitToProvider() async throws {
        let provider = LimitRecordingProvider()
        let coordinator = SearchCoordinator(providers: [provider])
        let limit = SearchRootLimit(sourceID: "nas-A", roots: ["/照片"])
        coordinator.search("报告", sources: ["nas-A"], rootLimit: limit, queryID: UUID()) { _ in }
        try await Task.sleep(for: .milliseconds(900))
        XCTAssertEqual(provider.receivedLimits.count, 1)
        XCTAssertEqual(provider.receivedLimits.first??.roots, ["/照片"])
        XCTAssertEqual(provider.receivedLimits.first??.sourceID, "nas-A")
    }

    func testCoordinatorWithoutLimitPassesNil() async throws {
        let provider = LimitRecordingProvider()
        let coordinator = SearchCoordinator(providers: [provider])
        coordinator.search("报告", sources: ["nas-A"], queryID: UUID()) { _ in }
        try await Task.sleep(for: .milliseconds(900))
        XCTAssertEqual(provider.receivedLimits.count, 1)
        XCTAssertNil(provider.receivedLimits.first ?? nil)
    }

    func testSchedulerKeepsRootLimitWhileQueued() async throws {
        let provider = LimitRecordingProvider()
        let scheduler = SearchScheduler(providers: [provider])
        let limit = SearchRootLimit(sourceID: "nas-A", roots: ["/照片"])
        scheduler.submit(text: "报告", queryID: UUID(), owner: .ui,
                         sources: ["nas-A"], rootLimit: limit) { _ in }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(provider.receivedLimits.count, 1)
        XCTAssertEqual(provider.receivedLimits.first??.roots, ["/照片"])
    }
}
