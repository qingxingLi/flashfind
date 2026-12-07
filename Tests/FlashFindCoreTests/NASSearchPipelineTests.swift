import XCTest
@testable import FlashFindCore

private let nasFixtureSource = SearchSource(id: "nas-fixture", name: "NAS 来源",
                                            type: .nas, displayName: "NAS 来源")

private func nasFixtureConfig() -> NASSourceConfig {
    NASSourceConfig(id: nasFixtureSource.id, name: nasFixtureSource.name, vendor: .synology,
                    host: "192.168.1.96", port: 5001, username: "nasuser", scope: "/示例共享")
}

@MainActor private final class ScriptGate {
    private(set) var arrived = false
    var open = false

    func enterAndWait() async {
        arrived = true
        let deadline=Date().addingTimeInterval(5)
        while !open && Date()<deadline { try? await Task.sleep(nanoseconds:1_000_000) }
    }
}

@MainActor private func waitUntil(_ timeout:Double=5,_ condition:()->Bool) async {
    let deadline=Date().addingTimeInterval(timeout)
    while !condition() && Date()<deadline { try? await Task.sleep(nanoseconds:5_000_000) }
}

@MainActor private final class ScriptProvider: SearchProvider {
    let source:SearchSource
    var delay:UInt64
    var fail:Bool

    var gate:ScriptGate?

    var emitted=0
    var cancelled=[UUID]()
    init(_ source:SearchSource,delay:UInt64=0,fail:Bool=false) { self.source=source;self.delay=delay;self.fail=fail }
    func cancel(queryID:UUID) { cancelled.append(queryID) }
    func search(_ text:String,queryID:UUID,emit:@escaping @MainActor(ProviderEvent)->Void) async {
        try? await Task.sleep(nanoseconds:delay)
        if let gate { await gate.enterAndWait() }

        emit(ProviderEvent(queryID:queryID,sourceID:source.id,results:fail ? [] : [SearchResult(id:source.id+text,name:text,relativePath:"/fixture/"+text,sourceID:source.id,sourceName:source.name,kind:"file",size:nil,localURL:nil)],state:fail ? .failed : .completed))
        emitted+=1
    }
}
@MainActor private final class FixtureBridge: MyNASBridgeTransport {
    var requests=[String](), messages=[[String:Any]]()
    var state="completed",error:String?,files=[[String:Any]]()
    func request(_ command:String,sourceID:String,queryID:String,fields:[String:Any],event:(([String:Any])->Void)?) async throws -> [String:Any] {
        requests.append(command);messages.append(fields)
        if command=="discover" { return ["event":"capabilities"] }
        if command=="login" { return ["event":"authState","state":"scopeReady"] }
        if command=="search" {
            event?(["event":"batch","sourceID":sourceID,"queryID":queryID,"files":files])
            var m:[String:Any]=["resultState":state,"isComplete":state=="completed"]
            if let error { m["error"]=["kind":error] };return m
        }
        return ["event":"controlAck"]
    }
}

final class NASSearchPipelineTests:XCTestCase {

    @MainActor func testFastLocalDoesNotWaitForNASAndNASFailureRetainsLocal() async {
        let gate=ScriptGate()
        let local=ScriptProvider(.local),nas=ScriptProvider(nasFixtureSource,fail:true),c=SearchCoordinator(providers:[local,nas])
        nas.gate=gate
        var events=[ProviderEvent]();c.search("资料") { events.append($0) }
        await waitUntil(2) { !events.isEmpty }
        XCTAssertEqual(events.map(\.sourceID),["local_mac"])
        gate.open=true
        await waitUntil(2) { events.count>=2 }
        XCTAssertEqual(events.flatMap(\.results).count,1);XCTAssertEqual(events.last?.state,.failed)
    }
    @MainActor func testFastNASDoesNotWaitForLocalAndLocalFailureRetainsNAS() async {
        let gate=ScriptGate()
        let local=ScriptProvider(.local,fail:true),nas=ScriptProvider(nasFixtureSource),c=SearchCoordinator(providers:[local,nas])
        local.gate=gate
        var events=[ProviderEvent]();c.search("odoo") { events.append($0) }
        await waitUntil(2) { !events.isEmpty }
        XCTAssertEqual(events.first?.sourceID,nasFixtureSource.id)
        gate.open=true
        await waitUntil(2) { events.count>=2 }
        XCTAssertEqual(events.flatMap(\.results).count,1);XCTAssertEqual(events.last?.state,.failed)
    }

    @MainActor func testNewQueryRejectsDeliberatelyLateOldEvents() async {
        let p=ScriptProvider(.local),gate=ScriptGate(),c=SearchCoordinator(providers:[p])
        p.gate=gate
        var old=[ProviderEvent](),new=[ProviderEvent]()
        let first=c.search("旧") { old.append($0) }
        await waitUntil { gate.arrived }
        XCTAssertTrue(gate.arrived,"假 Provider 没有进到闸门前，用例前提不成立")
        let second=c.search("新") { new.append($0) }   
        await waitUntil { p.cancelled.contains(first) }
        gate.open=true
        await waitUntil { !new.isEmpty }
        XCTAssertTrue(old.isEmpty,"旧查询的迟到批次必须被丢掉")
        XCTAssertEqual(new.map(\.queryID),[second]);XCTAssertTrue(p.cancelled.contains(first));XCTAssertNotEqual(first,second)
    }

    @MainActor func testTypingSearchesLocalFirstThenRemoteAfterDebounce() async {
        let local=ScriptProvider(.local),nas=ScriptProvider(nasFixtureSource)
        let c=SearchCoordinator(providers:[local,nas])
        c.localDebounceNanoseconds=30_000_000
        c.remoteDebounceNanoseconds=60_000_000
        var events=[ProviderEvent]()

        c.searchDebounced("o", rootLimit: nil, includeRemote: false, queryID: UUID()) { events.append($0) }
        c.searchDebounced("od", rootLimit: nil, includeRemote: false, queryID: UUID()) { events.append($0) }
        c.searchDebounced("odoo", rootLimit: nil, includeRemote: false, queryID: UUID()) { events.append($0) }
        await waitUntil(0.6) { !events.filter { $0.sourceID=="local_mac" }.isEmpty }
        await waitUntil(0.6) { !events.filter { $0.sourceID==nasFixtureSource.id }.isEmpty }
        XCTAssertEqual(events.filter { $0.sourceID==nasFixtureSource.id }.count, 1,
                       "连打只发最后一次远端")
        let startedAt = DispatchTime.now().uptimeNanoseconds
        c.searchDebounced("odoo2", rootLimit: nil, includeRemote: true, queryID: UUID()) { events.append($0) }
        await waitUntil(0.6) { events.filter { $0.sourceID==nasFixtureSource.id }.count >= 2 }
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - startedAt) / 1_000_000
        XCTAssertLessThan(elapsed, 400, "回车必须立即出结果：不许再有 600ms 防抖")
    }

    @MainActor func testRemoteDebounceDefaultsTo350ms() {
        let c = SearchCoordinator(providers: [])
        XCTAssertEqual(c.remoteDebounceNanoseconds, 350_000_000)
    }

    @MainActor func testRemoteOnlySearchSkipsTheLocalProvider() async {
        let local=ScriptProvider(.local),nas=ScriptProvider(nasFixtureSource)
        let c=SearchCoordinator(providers:[local,nas])
        var events=[ProviderEvent]()
        c.searchDebounced("odoo", rootLimit: nil, includeRemote: true, includeLocal: false,
                          queryID: UUID()) { events.append($0) }
        await waitUntil(0.6) { !events.filter { $0.sourceID==nasFixtureSource.id }.isEmpty }
        XCTAssertEqual(events.filter { $0.sourceID=="local_mac" }.count, 0,
                       "补搜远端不许再跑一遍本机")
        XCTAssertEqual(events.filter { $0.sourceID==nasFixtureSource.id }.count, 1)
    }

    @MainActor func testImmediateSearchSkipsDebounce() async {
        let nas=ScriptProvider(nasFixtureSource),c=SearchCoordinator(providers:[nas])
        var events=[ProviderEvent]()
        c.search("odoo") { events.append($0) }
        try? await Task.sleep(nanoseconds:120_000_000)
        XCTAssertEqual(events.count, 1)

        XCTAssertEqual(nas.cancelled.count, 0)
    }

    @MainActor func testFinderPathBoundaryRejectsTraversalAndForeignShare() async throws {
        let provider = NASSearchProvider(bridge: FixtureBridge(), config: nasFixtureConfig(), port: 5001)
        let foreign = SearchResult(id: "x", name: "p", relativePath: "/etc/passwd",
                                   sourceID: nasFixtureSource.id, sourceName: "NAS 来源",
                                   kind: "file", size: nil, localURL: nil)
        do { _ = try await provider.verifiedFileURL(foreign); XCTFail("跨共享必须拒绝") } catch {}
        let traversal = SearchResult(id: "y", name: "p", relativePath: "/示例共享/../../etc/passwd",
                                     sourceID: nasFixtureSource.id, sourceName: "NAS 来源",
                                     kind: "file", size: nil, localURL: nil)
        do { _ = try await provider.verifiedFileURL(traversal); XCTFail("路径穿越必须拒绝") } catch {}
        let other = SearchResult(id: "z", name: "p", relativePath: "/示例共享/a.txt",
                                 sourceID: "local_mac", sourceName: "本机",
                                 kind: "file", size: nil, localURL: nil)
        do { _ = try await provider.verifiedFileURL(other); XCTFail("非本来源必须拒绝") } catch {}
    }

    @MainActor func testResultParserRejectsOutOfScopeRows() {
        let provider = NASSearchProvider(bridge: FixtureBridge(), config: nasFixtureConfig(), port: 5001)
        let outside: [String: Any] = ["path": "/home/other/secret.txt", "name": "s", "id": "a",
                        "sourceID": nasFixtureSource.id, "fileType": "file"]
        XCTAssertNil(provider.result(outside), "授权共享外的路径必须丢弃")

        let nul: [String: Any] = ["path": "/示例共享/a\u{0000}b.txt", "name": "n", "id": "b",
                                  "sourceID": nasFixtureSource.id, "fileType": "file"]
        XCTAssertNil(provider.result(nul), "含 NUL 的路径必须丢弃")
        let eaDir: [String: Any] = ["path": "/示例共享/子/@eaDir/x", "name": "d", "id": "c",
                     "sourceID": nasFixtureSource.id, "fileType": "folder"]
        XCTAssertNil(provider.result(eaDir), "@eaDir 伪影目录必须丢弃")
        let ok: [String: Any] = ["path": "/示例共享/odoo项目资料/odoo.txt", "name": "odoo.txt", "id": "d",
                  "sourceID": nasFixtureSource.id, "fileType": "file", "size": 1318]
        XCTAssertNotNil(provider.result(ok), "正常结果必须保留")
    }

    @MainActor func testCancelRejectsDelayedBatches() async {
        let p=ScriptProvider(.local),gate=ScriptGate(),c=SearchCoordinator(providers:[p])
        p.gate=gate
        var events=[ProviderEvent]()
        let id=c.search("odoo") { events.append($0) }
        await waitUntil { gate.arrived }
        XCTAssertTrue(gate.arrived, "假 Provider 没有进到闸门前，用例前提不成立")
        c.cancel()
        gate.open=true
        await waitUntil { p.emitted==1 }
        XCTAssertTrue(events.isEmpty)
        XCTAssertEqual(p.cancelled,[id])
    }
    @MainActor func testSingleCharacterBlocksOnlyNAS() async throws {
        let bridge=FixtureBridge(),nas=NASSearchProvider(bridge:bridge,config:nasFixtureConfig(),port:5001),local=ScriptProvider(.local),c=SearchCoordinator(providers:[nas,local]);var events=[ProviderEvent]()
        c.search("e") { events.append($0) };try? await Task.sleep(nanoseconds:40_000_000)
        XCTAssertEqual(events.first(where:{$0.sourceID==nas.source.id})?.state,.blocked)
        XCTAssertEqual(events.first(where:{$0.sourceID==local.source.id})?.results.count,1)
        XCTAssertFalse(bridge.requests.contains("search"))
    }
    @MainActor func testLegalZeroCompletesWithoutDegradationAndSeparateBudgets() async throws {
        let b=FixtureBridge(),p=NASSearchProvider(bridge:b,config:nasFixtureConfig(),port:5001);_=try await p.discover();try await p.login(account:"fixture",password:"fixture-only")
        var events=[ProviderEvent]();await p.search("zzz不存在xyz",queryID:UUID()) { events.append($0) }
        XCTAssertEqual(events.last?.state,.completed);XCTAssertTrue(events.last?.isTerminal==true)
        XCTAssertEqual(b.messages[0]["requestBudgetMs"] as? Int,30_000);XCTAssertEqual(b.messages[0]["queryBudgetMs"] as? Int,60_000)
        _=try await p.discover();XCTAssertEqual(b.requests.filter{$0=="discover"}.count,1)
    }
    @MainActor func testTimeoutIsDistinctAndEntersCooldownWithoutFallback() async throws {
        let b=FixtureBridge(),p=NASSearchProvider(bridge:b,config:nasFixtureConfig(),port:5001);_=try await p.discover();try await p.login(account:"fixture",password:"fixture-only");b.state="timedOut"
        var events=[ProviderEvent]();await p.search("资料",queryID:UUID()) { events.append($0) };XCTAssertEqual(events.last?.state,.timedOut)
        await p.search("odoo",queryID:UUID()) { events.append($0) };XCTAssertEqual(events.last?.state,.degraded)
        XCTAssertEqual(b.requests.filter{$0=="search"}.count,1);XCTAssertFalse(b.requests.contains("list"))
    }
    @MainActor func testCooldownAllowsOneLaterSuccessfulRetry() async throws {
        var time=Date(timeIntervalSince1970:1000)
        let b=FixtureBridge(),p=NASSearchProvider(bridge:b,config:nasFixtureConfig(),port:5001,now:{time});_=try await p.discover();try await p.login(account:"fixture",password:"fixture-only")
        b.state="timedOut";var events=[ProviderEvent]();await p.search("资料",queryID:UUID()) { events.append($0) }
        await p.search("资料",queryID:UUID()) { events.append($0) };XCTAssertEqual(b.requests.filter{$0=="search"}.count,1)
        time=time.addingTimeInterval(16);b.state="completed";await p.search("资料",queryID:UUID()) { events.append($0) }
        XCTAssertEqual(events.last?.state,.completed);XCTAssertEqual(b.requests.filter{$0=="search"}.count,2)
    }
    @MainActor func testMalformedEvidenceThenEmptyIsSuspectedWithoutTraversal() async throws {
        var time=Date(timeIntervalSince1970:1000)
        let b=FixtureBridge(),p=NASSearchProvider(bridge:b,config:nasFixtureConfig(),port:5001,now:{time});_=try await p.discover();try await p.login(account:"fixture",password:"fixture-only")
        b.state="failed";b.error="ProtocolViolation";var events=[ProviderEvent]();await p.search("资料",queryID:UUID()) { events.append($0) }
        time=time.addingTimeInterval(16);b.state="completed";b.error=nil;await p.search("资料",queryID:UUID()) { events.append($0) }
        XCTAssertEqual(events.last?.state,.degraded);XCTAssertFalse(b.requests.contains("list"))
    }
    @MainActor func testUnknownMetadataAndUnsafeNASPath() {
        let p=NASSearchProvider(bridge:FixtureBridge(),config:nasFixtureConfig(),port:5001)
        let m:[String:Any]=["id":"test","name":"not-present.txt","path":"/示例共享/not-present.txt","fileType":"text","sourceID":p.source.id]
        let row=p.result(m);XCTAssertNil(row?.size);XCTAssertNil(row?.modifiedDate);XCTAssertEqual(row?.canOpen,false);XCTAssertEqual(row?.sourceType,.nas)
        var bad=m;bad["path"]="/示例共享/../secret";XCTAssertNil(p.result(bad));bad["path"]="/other/file";XCTAssertNil(p.result(bad))
    }

    @MainActor func testCancelledQueryYieldsNoBatchesAndNextQueryCompletes() async throws {
        guard let root = coreResourceRoot() else { throw XCTSkip("缺少已编译的 MyNAS 核心，先跑 scripts/build.sh core") }
        let stateDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ff2-mock-bridge-\(UUID().uuidString)", isDirectory: true)
        let bridge=MyNASProcessBridge(executable:root.appendingPathComponent("bin/mynas-core"),stateDirectory:stateDirectory)
        defer { bridge.shutdown(); try? FileManager.default.removeItem(at: stateDirectory) }
        var protocolEvents=[[String:Any]]();bridge.observeProtocol={protocolEvents.append($0)}
        let discovered=try await bridge.command("discover",sourceID:nasFixtureSource.id,fields:["mode":"mock","vendor":"synology","endpoint":"https://192.168.1.96:5001","scope":"/允许共享","mockCount":451,"mockDelayMs":100])
        XCTAssertEqual(discovered["mockOnly"] as? Bool,true)
        _=try await bridge.command("login",sourceID:nasFixtureSource.id,fields:["account":"fixture","password":"fixture-only"])
        _=try await bridge.command("selectScope",sourceID:nasFixtureSource.id,fields:["scopes":["/允许共享"]])
        let a=UUID().uuidString,b=UUID().uuidString;var oldCount=0,nextCount=0
        let task=Task { try await bridge.command("search",sourceID:nasFixtureSource.id,queryID:a,fields:["query":"资料"]) { m in oldCount += (m["files"] as? [Any])?.count ?? 0 } }
        try? await Task.sleep(nanoseconds:50_000_000)
        _=try await bridge.command("cancel",sourceID:nasFixtureSource.id,queryID:a)
        let next=try await bridge.command("search",sourceID:nasFixtureSource.id,queryID:b,fields:["query":"odoo"]) { m in nextCount += (m["files"] as? [Any])?.count ?? 0 }
        let old=try await task.value
        XCTAssertEqual(oldCount,0);XCTAssertEqual(nextCount,451)
        XCTAssertEqual(next["resultState"] as? String,"completed");XCTAssertEqual(next["cleanupState"] as? String,"cleaned");XCTAssertEqual(next["reportedTotal"] as? Int,451)
        XCTAssertEqual(old["resultState"] as? String,"cancelled");XCTAssertEqual(old["cleanupState"] as? String,"cleaned")
        _=try await bridge.command("disconnect",sourceID:nasFixtureSource.id)
    }
}

private func coreResourceRoot() -> URL? {
    if let path = ProcessInfo.processInfo.environment["FF_MYNAS_RESOURCE_ROOT"] {
        return URL(fileURLWithPath: path)
    }
    let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Resources/MyNAS")
    let binary = root.appendingPathComponent("bin/mynas-core")
    guard FileManager.default.fileExists(atPath: binary.path) else { return nil }
    return root
}
