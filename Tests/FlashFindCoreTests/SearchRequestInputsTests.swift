import XCTest
@testable import FlashFindCore

final class SearchRequestInputsTests: XCTestCase {

    private func assemble(localEnabled: Bool = true, masterEnabled: Bool = true,
                          scopeIncludesLocal: Bool = true, scopeIncludesNAS: Bool = true,
                          providers: [(id: String, ready: Bool)] = [("cfg-1", true)],
                          configs: [(id: String, sourceID: String, enabled: Bool, scopes: [String])]
                            = [("cfg-1", "cfg1", true, ["/照片"])],
                          target: SearchTarget = .unrestricted) -> SearchRequestInputs {
        SearchRequestInputs.assemble(localEnabled: localEnabled, masterEnabled: masterEnabled,
                                     scopeIncludesLocal: scopeIncludesLocal,
                                     scopeIncludesNAS: scopeIncludesNAS,
                                     providers: providers, configs: configs, target: target)
    }

    func testNASScopeExcludesLocalAndApps() {
        let inputs = assemble(scopeIncludesLocal: false)
        XCTAssertFalse(inputs.includeLocal)
        XCTAssertFalse(inputs.includeApps, "应用搜索跟随本机作用域：NAS 作用域下不搜应用")
        XCTAssertTrue(inputs.includeNAS)
    }

    func testLocalScopeExcludesNAS() {
        let inputs = assemble(scopeIncludesNAS: false)
        XCTAssertTrue(inputs.includeLocal)
        XCTAssertTrue(inputs.includeApps)
        XCTAssertFalse(inputs.includeNAS)
    }

    func testMasterSwitchOffExcludesNAS() {
        let inputs = assemble(masterEnabled: false)
        XCTAssertFalse(inputs.includeNAS)
        XCTAssertTrue(inputs.includeLocal)
    }

    func testLocalSwitchOffExcludesLocalAndApps() {
        let inputs = assemble(localEnabled: false)
        XCTAssertFalse(inputs.includeLocal)
        XCTAssertFalse(inputs.includeApps)
        XCTAssertTrue(inputs.includeNAS)
    }

    func testCandidateEnabledIsLookedUpByConfigID() {
        let inputs = assemble(
            providers: [("cfg-1", true)],
            configs: [("cfg-1", "cfg1", false, ["/照片"]),
                      ("other", "cfg-1", true, ["/备份"])])
        XCTAssertEqual(inputs.nasCandidates.count, 1)
        XCTAssertEqual(inputs.nasCandidates[0].sourceID, "cfg-1", "候选的来源 ID 取 provider 字典的键")
        XCTAssertFalse(inputs.nasCandidates[0].enabled, "必须取 id= cfg-1 的配置（已停用），不是 sourceID= cfg-1 的那台")
    }

    func testAuthorizedRootsAreKeyedByProtocolSourceID() {
        let inputs = assemble()
        XCTAssertEqual(inputs.authorizedRoots["cfg1"], ["/照片"])
        XCTAssertNil(inputs.authorizedRoots["cfg-1"], "授权根的键是协议 sourceID，配置 id 查不到")
    }

    func testTargetIsPassedThroughWithNarrowingAndCompleteness() {
        let narrowed = assemble(target: .sourceRoot(sourceID: "cfg-1", root: "/照片"))
        XCTAssertTrue(narrowed.isNarrowed)
        XCTAssertFalse(narrowed.isCompleteForTarget)

        let complete = assemble(
            providers: [("cfg1", true)],
            configs: [("cfg1", "cfg1", true, ["/照片"])],
            target: .sourceRoot(sourceID: "cfg1", root: "/照片"))
        XCTAssertTrue(complete.isNarrowed)
        XCTAssertTrue(complete.isCompleteForTarget)

        let unrestricted = assemble()
        XCTAssertFalse(unrestricted.isNarrowed)
        XCTAssertTrue(unrestricted.isCompleteForTarget)
    }

    func testUnauthorizedRootMakesInputIncomplete() {
        let inputs = assemble(target: .sourceRoot(sourceID: "cfg1", root: "/别人的秘密"))
        XCTAssertFalse(inputs.isCompleteForTarget)
    }

    func testNotReadyCandidateMakesInputIncomplete() {
        let inputs = assemble(
            providers: [("cfg1", false)],
            configs: [("cfg1", "cfg1", true, ["/照片"])],
            target: .sourceRoot(sourceID: "cfg1", root: "/照片"))
        XCTAssertFalse(inputs.isCompleteForTarget)
    }
}
