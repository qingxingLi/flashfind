import XCTest
@testable import FlashFindCore

@MainActor
final class NASSourceConfigTests: XCTestCase {

    func testHostAcceptsIPv4AndDNSName() {
        XCTAssertEqual(EndpointProbe.host(of: "192.0.2.96"), "192.0.2.96")
        XCTAssertEqual(EndpointProbe.host(of: "192.0.2.88"), "192.0.2.88")
        XCTAssertEqual(EndpointProbe.host(of: "  nas.local "), "nas.local")
        XCTAssertEqual(EndpointProbe.host(of: "nas"), "nas")
    }

    func testHostStripsSchemePathAndUserInfo() {
        XCTAssertEqual(EndpointProbe.host(of: "https://192.0.2.96:5001/webapi/query.cgi"), "192.0.2.96")
        XCTAssertEqual(EndpointProbe.host(of: "http://nas.local/"), "nas.local")
        XCTAssertEqual(EndpointProbe.host(of: "user@192.0.2.96"), "192.0.2.96")
    }

    func testHostRejectsTraversalAndGarbage() {
        XCTAssertNil(EndpointProbe.host(of: "192.168.1..96"))
        XCTAssertNil(EndpointProbe.host(of: ""))
        XCTAssertNil(EndpointProbe.host(of: "   "))
        XCTAssertNil(EndpointProbe.host(of: "-bad-.host"))
        XCTAssertNil(EndpointProbe.host(of: "nas host"))
    }

    func testHostDiscardsPathInsteadOfFailing() {

        XCTAssertEqual(EndpointProbe.host(of: "192.0.2.96/../etc/passwd"), "192.0.2.96")
    }

    func testNormalizeHostKeepsUserTypedPort() {
        var config = NASSourceConfig(host: "192.0.2.88:5003")
        config.normalizeHost()
        XCTAssertEqual(config.hostName, "192.0.2.88")
        XCTAssertEqual(config.port, 5003)
    }

    func testNormalizeHostStripsSchemeAndPath() {
        var config = NASSourceConfig(host: "https://192.0.2.96:5001/webapi")
        config.normalizeHost()
        XCTAssertEqual(config.hostName, "192.0.2.96")
        XCTAssertEqual(config.port, 5001)
    }

    func testNormalizeHostRejectsOutOfRangePort() {

        var config = NASSourceConfig(host: "192.0.2.96:99999")
        config.normalizeHost()
        XCTAssertNotEqual(config.hostName, "192.0.2.96:99999")
    }

    func testNormalizeHostLeavesEmptyAlone() {
        var config = NASSourceConfig(host: "")
        config.normalizeHost()
        XCTAssertEqual(config.host, "")
    }

    func testSourceIDIsProtocolSafeAndStable() {
        let config = NASSourceConfig(id: "abc-123_XYZ", host: "192.0.2.96")

        XCTAssertEqual(config.sourceID, "abc-123_XYZ")

        XCTAssertEqual(config.sourceID, config.sourceID)
    }

    func testSourceIDSanitizesUnsafeCharacters() {
        var config = NASSourceConfig(id: "a b/c:d")

        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-")
        XCTAssertTrue(config.sourceID.unicodeScalars.dropFirst(4).allSatisfy { allowed.contains($0) })
    }

    func testTwoSourcesGetDistinctIDs() {
        let a = NASSourceConfig(id: "nas-a", host: "192.0.2.96")
        let b = NASSourceConfig(id: "nas-b", host: "192.0.2.88")
        XCTAssertNotEqual(a.sourceID, b.sourceID)
    }

    func testSearchConfiguredRequiresScope() {
        var config = NASSourceConfig(host: "192.0.2.96", port: 5001, username: "nasuser")
        XCTAssertTrue(config.isConnectConfigured)
        XCTAssertFalse(config.isSearchConfigured, "没选搜索位置时不能算可搜索")
        config.scopes = ["/示例共享"]
        XCTAssertTrue(config.isSearchConfigured)
    }

    func testSearchConfiguredRejectsRootScope() {
        var config = NASSourceConfig(host: "192.0.2.96", port: 5001, username: "nasuser", scopes: ["/"])
        XCTAssertFalse(config.isSearchConfigured, "整盘范围不是合法的搜索位置")
    }

    func testConnectConfiguredRequiresUsername() {
        let config = NASSourceConfig(host: "192.0.2.96", port: 5001, username: "  ")
        XCTAssertFalse(config.isConnectConfigured)
    }

    func testConnectConfiguredWhenPortOnlyInAddress() {
        let config = NASSourceConfig(host: "192.0.2.96:5001", username: "nasuser")
        XCTAssertFalse(config.hasPort)
        XCTAssertTrue(config.hasEffectivePort)
        XCTAssertTrue(config.isConnectConfigured)
    }

    func testSearchConfiguredWhenPortOnlyInAddress() {
        let config = NASSourceConfig(host: "192.0.2.96:5001", username: "nasuser",
                                     scopes: ["/示例共享"])
        XCTAssertTrue(config.isSearchConfigured)
    }

    func testNotConfiguredWithoutAnyPort() {
        let config = NASSourceConfig(host: "192.0.2.96", username: "nasuser")
        XCTAssertFalse(config.isConnectConfigured)
    }

    func testNonSynologyVendorIsStillConnectConfigured() {
        let config = NASSourceConfig(vendor: .qnap, host: "192.0.2.50", port: 8080,
                                     username: "admin")
        XCTAssertFalse(config.vendor.nativelySupported)
        XCTAssertTrue(config.isConnectConfigured)
    }

    func testFnOSIsConfiguredWithoutAccount() {
        var config = NASSourceConfig(vendor: .fnos, host: "192.0.2.96", port: 5666)
        XCTAssertTrue(config.isConnectConfigured, "飞牛没有账号这一项")
        XCTAssertFalse(config.isSearchConfigured, "还没选搜索位置时不算可搜索")
        config.scopes = ["/vol1/1000"]
        XCTAssertTrue(config.isSearchConfigured, "选了位置就该算可搜索")
    }

    func testDisplayNameFallsBackToVendor() {
        XCTAssertEqual(NASSourceConfig(name: "").displayName, "群晖 Synology")
        XCTAssertEqual(NASSourceConfig(name: "  办公室 NAS  ").displayName, "办公室 NAS")
    }

    func testCandidatePortsCoverRealSynologyLayouts() {

        XCTAssertEqual(Set(EndpointProbe.candidatePorts), [443, 5000, 5001, 5003, 5005])
    }

    func testAPIInfoRequiresBothAuthAndFileStation() throws {
        let good = """
        {"data":{"SYNO.API.Auth":{"minVersion":1,"maxVersion":7},"SYNO.FileStation.Info":{"minVersion":1,"maxVersion":2}}}
        """
        XCTAssertTrue(EndpointProbe.parseAPIInfo(Data(good.utf8)))

        let portal = #"{"data":{"SYNO.API.Auth":{"minVersion":1,"maxVersion":7}}}"#
        XCTAssertFalse(EndpointProbe.parseAPIInfo(Data(portal.utf8)))
        XCTAssertFalse(EndpointProbe.parseAPIInfo(Data(#"{"data":{}}"#.utf8)))
        XCTAssertFalse(EndpointProbe.parseAPIInfo(nil))

        XCTAssertFalse(EndpointProbe.parseAPIInfo(Data("<html>login</html>".utf8)))
    }

    func testFirstWorkingTriesPortsInOrder() async {
        var tried: [Int] = []
        let hit = await EndpointProbe.firstWorking(host: "192.0.2.88", ports: [5001, 5003, 443]) { port in
            tried.append(port)
            return port == 5003 ? EndpointProbe.Candidate(port: port, endpoint: "https://192.0.2.88:5003", hasFileStation: true) : nil
        }
        XCTAssertEqual(tried, [5001, 5003], "找到就停，不该继续往后试")
        XCTAssertEqual(hit?.port, 5003)
    }

    func testFirstWorkingReturnsNilWhenNothingAnswers() async {
        let hit = await EndpointProbe.firstWorking(host: "192.0.2.88", ports: [5001, 5000]) { _ in nil }
        XCTAssertNil(hit)
    }

    func testScopePrefixMatchesOnlyAuthorizedShare() throws {
        let provider = NASSearchProvider(bridge: NoopBridge(), config: fixture(host: "192.0.2.88", scope: "/示例共享"), port: 5003)
        let locator = provider.locatorSnapshot
        XCTAssertEqual(locator.scopePrefixes, ["/示例共享/"])
        XCTAssertEqual(locator.host, "192.0.2.88")
        XCTAssertEqual(locator.shares, ["示例共享"])
        XCTAssertTrue(locator.contains(path: "/示例共享/质量/a.xlsx"))
        XCTAssertFalse(locator.contains(path: "/照片/a.jpg"), "别的共享不能被当成本来源的结果")

        XCTAssertFalse(locator.contains(path: "/示例共享X/a.jpg"))
    }

    func testTwoSourcesDoNotAcceptEachOthersPaths() throws {
        let first = NASSearchProvider(bridge: NoopBridge(), config: fixture(host: "192.0.2.96", scope: "/示例共享"), port: 5001)
        let second = NASSearchProvider(bridge: NoopBridge(), config: fixture(host: "192.0.2.88", scope: "/工程部"), port: 5003)
        let row = SearchResult(id: "x", name: "a.txt", relativePath: "/示例共享/a.txt",
                               sourceID: second.source.id, sourceName: second.source.displayName,
                               kind: "file", size: nil, localURL: nil)

        XCTAssertThrowsError(try second.resolve(row, in: [], snapshot: first.locatorSnapshot))
    }

    func testPathTraversalInsideScopeIsRejected() throws {
        let provider = NASSearchProvider(bridge: NoopBridge(), config: fixture(host: "192.0.2.96", scope: "/示例共享"), port: 5001)
        for bad in ["/示例共享/../../etc/passwd", "/示例共享/..", "/示例共享/a//b"] {
            let row = SearchResult(id: "x", name: "b", relativePath: bad,
                                   sourceID: provider.source.id, sourceName: provider.source.displayName,
                                   kind: "file", size: nil, localURL: nil)
            XCTAssertThrowsError(try provider.resolve(row, in: [], snapshot: provider.locatorSnapshot), bad)
        }
    }

    func testLocatorUpdatesWhenScopeChanges() async throws {
        let provider = NASSearchProvider(bridge: NoopBridge(), config: fixture(host: "192.0.2.96", scope: "/示例共享"), port: 5001)
        XCTAssertEqual(provider.locatorSnapshot.shares, ["示例共享"])
        provider.updateConfig(fixture(host: "192.0.2.96", scope: "/工程部"))
        XCTAssertEqual(provider.locatorSnapshot.scopePrefixes, ["/工程部/"], "换范围后后台核验必须跟着换")
    }

    func testWholeRootScopeCoversEveryPath() throws {
        let provider = NASSearchProvider(bridge: NoopBridge(), config: fixture(host: "192.0.2.88", scope: "/"), port: 5001)
        let locator = provider.locatorSnapshot
        XCTAssertEqual(locator.scopePrefixes, ["/"], "整根授权的前缀就是 /")
        XCTAssertTrue(locator.contains(path: "/AIR/x.rar"))
        XCTAssertTrue(locator.contains(path: "/a/b/c/d.txt"), "任意深度都算在整根之下")
        XCTAssertEqual(locator.owningRoot(path: "/AIR/x.rar"), "/")
        XCTAssertNil(locator.owningShare(root: "/"), "整根不是某一个 SMB 共享，不该给出空共享名")
    }

    func testWholeRootScopeStillRejectsForeignRows() throws {
        let provider = NASSearchProvider(bridge: NoopBridge(), config: fixture(host: "192.0.2.88", scope: "/"), port: 5001)
        let row = SearchResult(id: "x", name: "a.txt", relativePath: "/AIR/a.txt",
                               sourceID: "another-source", sourceName: "另一台",
                               kind: "file", size: nil, localURL: nil)
        XCTAssertThrowsError(try provider.resolve(row, in: [], snapshot: provider.locatorSnapshot))
    }

    func testConfigRoundTripsThroughJSON() throws {
        var original = NASSourceConfig(id: "s1", name: "办公室 NAS", vendor: .synology,
                                       host: "192.0.2.88", port: 5003, username: "nasuser",
                                       scope: "/示例共享", certificateSHA256: "abc", enabled: true,
                                       smbUsername: "nasuser", rememberPassword: true)
        original.normalizeHost()
        let data = try JSONEncoder().encode([original])
        let decoded = try JSONDecoder().decode([NASSourceConfig].self, from: data)
        XCTAssertEqual(decoded, [original])
    }

    func testConfigNeverStoresPassword() throws {
        let config = fixture(host: "192.0.2.96", scope: "/示例共享")
        let text = String(decoding: try JSONEncoder().encode(config), as: UTF8.self)

        let forbidden = ["\"password\"", "\"passwd\"", "\"secret\"", "\"otp\"", "\"credential\""]
        for key in forbidden {
            XCTAssertFalse(text.lowercased().contains(key), "配置里不能出现 \(key)")
        }
    }

    func testNASNeedsAtLeastTwoCharacters() {
        XCTAssertFalse(NASQueryPolicy.accepted(""))
        XCTAssertFalse(NASQueryPolicy.accepted("a"), "一个字符不发起 NAS 请求")
        XCTAssertTrue(NASQueryPolicy.accepted("od"))
        XCTAssertTrue(NASQueryPolicy.accepted("质量"))
    }

    func testNASRejectsGlobAndMixedNoise() {

        XCTAssertFalse(NASQueryPolicy.accepted("*.xlsx"))
        XCTAssertFalse(NASQueryPolicy.accepted("质量*"))

        XCTAssertTrue(NASQueryPolicy.accepted("a-b"), "分隔符不计入，但两侧字符计入")
        XCTAssertFalse(NASQueryPolicy.accepted("a-"), "只有一个有效字符")
        XCTAssertFalse(NASQueryPolicy.accepted("-"))

        XCTAssertFalse(NASQueryPolicy.accepted("a/b"))
        XCTAssertFalse(NASQueryPolicy.accepted("a\\b"))
    }

    func testNASLiteralBoundaryCases() {
        for query in ["资料", "odoo", "20", " a b ", "合同.pdf"] {
            XCTAssertTrue(NASQueryPolicy.accepted(query), query)
        }
        for query in ["e", "0", " 资 ", "*", "a*", "0?", "**", "a/", "ab*", "ab[0]", "🔥🔥", "aa\\", "a-."] {
            XCTAssertFalse(NASQueryPolicy.accepted(query), query)
        }
    }

    func fixture(host: String, scope: String) -> NASSourceConfig {
        NASSourceConfig(id: host.replacingOccurrences(of: ".", with: "-"),
                        name: "测试 NAS", vendor: .synology, host: host, port: 5001,
                        username: "nasuser", scope: scope)
    }
}

@MainActor private final class NoopBridge: MyNASBridgeTransport {
    func request(_ command: String, sourceID: String, queryID: String,
                 fields: [String: Any], event: (([String: Any]) -> Void)?) async throws -> [String: Any] {
        throw FlashFindError.message("noop")
    }
}

@MainActor private final class ScriptedBridge: MyNASBridgeTransport {
    var responses: [String: [String: Any]] = [:]
    private(set) var calls: [String] = []

    func request(_ command: String, sourceID: String, queryID: String,
                 fields: [String: Any], event: (([String: Any]) -> Void)?) async throws -> [String: Any] {
        calls.append(command)
        guard let response = responses[command] else {
            throw FlashFindError.message("未预期的命令：\(command)")
        }
        return response
    }
}

@MainActor private final class CapturingBridge: MyNASBridgeTransport {
    private(set) var lastFields: [String: Any] = [:]
    private(set) var commandCount = 0

    func request(_ command: String, sourceID: String, queryID: String,
                 fields: [String: Any], event: (([String: Any]) -> Void)?) async throws -> [String: Any] {
        commandCount += 1
        lastFields = fields
        return ["event": "capabilities", "vendor": fields["vendor"] as? String ?? "generic"]
    }
}

@MainActor
final class NASPortAndMountTests: XCTestCase {

    func testPortIsRequiredForConnect() {
        var config = NASSourceConfig(host: "192.0.2.96", username: "nasuser")
        XCTAssertFalse(config.hasPort, "端口没填时不算配置完整")
        XCTAssertFalse(config.isConnectConfigured)
        config.port = 5001
        XCTAssertTrue(config.hasPort)
        XCTAssertTrue(config.isConnectConfigured)
    }

    func testOutOfRangePortIsRejected() {
        var config = NASSourceConfig(host: "192.0.2.96", port: 0, username: "nasuser")
        XCTAssertFalse(config.hasPort)
        config.port = 70000
        XCTAssertFalse(config.hasPort, "越界端口不可用")
        config.port = -1
        XCTAssertFalse(config.hasPort)
    }

    func testPortTypedInHostIsExtracted() {
        var config = NASSourceConfig(host: "192.0.2.88:5003")
        config.normalizeHost()
        XCTAssertEqual(config.hostName, "192.0.2.88")
        XCTAssertEqual(config.port, 5003)
        XCTAssertTrue(config.hasPort)
    }

    func testSecondSynologyUsesItsOwnPort() {

        var config = NASSourceConfig(host: "192.0.2.88", port: 5003, username: "nasuser")
        config.normalizeHost()
        XCTAssertEqual(config.port, 5003)
        XCTAssertEqual(EndpointProbe.host(of: config.host), "192.0.2.88")
    }

    func testMountTargetBuildsSafeSMBURL() throws {
        let target = SMBMountService.Target(host: "192.0.2.96", share: "示例共享", username: "nasuser")
        let url = try XCTUnwrap(target.smbURL)
        XCTAssertEqual(url.scheme, "smb")
        XCTAssertEqual(url.host, "192.0.2.96")
        XCTAssertNil(url.password, "URL 里绝不能出现密码")
    }

    func testMountRejectsTraversalInShareName() async {
        let service = SMBMountService()
        for bad in ["../etc", "a/b", "", ".."] {
            let target = SMBMountService.Target(host: "192.0.2.96", share: bad)
            do {
                _ = try await service.mount(target)
                XCTFail("共享名 \(bad) 不应被接受")
            } catch {  }
        }
    }

    func testMountRejectsMalformedHost() async {
        let service = SMBMountService()
        for bad in ["", "192.0.2.96/../x", "a/b"] {
            let target = SMBMountService.Target(host: bad, share: "示例共享")
            do {
                _ = try await service.mount(target)
                XCTFail("主机名 \(bad) 不应被接受")
            } catch {  }
        }
    }

    func testResolveUnderMountRejectsEscape() async throws {
        let service = SMBMountService()
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("mount-root", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for bad in ["../escape.txt", "a/../../escape.txt", "./x"] {
            do {
                _ = try await service.resolve(relativePath: bad, under: root)
                XCTFail("路径 \(bad) 不应被接受")
            } catch {  }
        }
    }

    func testExistingMountIsNilWhenNotMounted() async {
        let service = SMBMountService()

        let target = SMBMountService.Target(host: "198.51.100.7", share: "flashfind-not-mounted-probe")
        let existing = await service.existingMount(for: target)
        XCTAssertNil(existing)
    }
}

@MainActor
final class MyNASBridgeTerminalEventTests: XCTestCase {

    func testAllDartTerminalEventsAreRecognised() {
        for name in ["capabilities", "trustState", "scopeState", "searchReturned",
                     "disconnected", "cancelled", "error", "certificateTrustRequired",
                     "authChallenge"] {
            XCTAssertTrue(MyNASProcessBridge.isTerminalEvent(name, message: [:]), name)
        }
        XCTAssertTrue(MyNASProcessBridge.isTerminalEvent("terminal", message: [:]))
        XCTAssertTrue(MyNASProcessBridge.isTerminalEvent("authState", message: ["state": "authenticated"]))
        XCTAssertTrue(MyNASProcessBridge.isTerminalEvent("authState", message: ["state": "scopeReady"]))
        XCTAssertTrue(MyNASProcessBridge.isTerminalEvent("controlAck", message: [:]))
        XCTAssertTrue(MyNASProcessBridge.isTerminalEvent("sourceState", message: ["state": "disconnected"]))
        XCTAssertTrue(MyNASProcessBridge.isTerminalEvent("batch", message: ["queryID": "none"]))

        for stale in ["loggedIn", "shares", "listed"] {
            XCTAssertFalse(MyNASProcessBridge.isTerminalEvent(stale, message: [:]), stale)
        }
        XCTAssertFalse(MyNASProcessBridge.isTerminalEvent("authState", message: ["state": "pending"]))
        XCTAssertFalse(MyNASProcessBridge.isTerminalEvent("batch", message: ["queryID": "q1"]))
    }

    func testAuthStateBothAccepted() {
        for state in ["authenticated", "scopeReady"] {
            XCTAssertTrue(MyNASProcessBridge.isTerminalEvent("authState", message: ["state": state]),
                          "登录成功态 \(state) 未被识别，等待会挂死")
        }
    }
}

@MainActor
final class SourceReviewRegressionTests: XCTestCase {

    func testSourceIDNeverEmitsCharactersDartRejects() {
        let dartAllowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-")
        for raw in ["nas.office", "a.b.c", "with space", "with/slash", "中文", "a.b-c_d"] {
            let generated = NASSourceConfig(id: raw, host: "192.0.2.96").sourceID
            XCTAssertTrue(generated.allSatisfy { dartAllowed.contains($0) },
                          "\(raw) 生成的 sourceID 含 Dart 不接受的字符：\(generated)")
            XCTAssertLessThanOrEqual(generated.count, 64, "sourceID 超长会被 Dart 拒绝")
        }
    }

    func testSourceIDHasNoDotEvenWhenInputIsValid() {
        XCTAssertFalse(NASSourceConfig(id: "nas.office", host: "h").sourceID.contains("."))
    }

    func testSourceIDKeepsAlreadyLegalIdentifier() {
        XCTAssertEqual(NASSourceConfig(id: "nas_abc-123_XYZ", host: "h").sourceID, "nas_abc-123_XYZ")
    }

    func testHostnameWithHyphenIsAccepted() {

        XCTAssertEqual(EndpointProbe.host(of: "disk-station"), "disk-station")
        XCTAssertEqual(EndpointProbe.host(of: "nas-home.local"), "nas-home.local")
        XCTAssertEqual(EndpointProbe.host(of: "my-nas.lan"), "my-nas.lan")
    }

    func testHostnameStillRejectsMalformed() {
        for bad in ["a..b", "-lead.local", "trail-.local", "a..b.c", "", "   ", "nas host"] {
            XCTAssertNil(EndpointProbe.host(of: bad), "不该接受 \(bad)")
        }
    }
}

@MainActor
final class MultiScopeSelectionTests: XCTestCase {

    func testConfigKeepsMultipleScopesInOrder() {
        let config = NASSourceConfig(host: "192.0.2.88", port: 5003, username: "u",
                                    scopes: ["/docker", "/home", "/示例共享"])
        XCTAssertEqual(config.scopes, ["/docker", "/home", "/示例共享"])

        XCTAssertEqual(config.scope, "/docker")
        XCTAssertTrue(config.isSearchConfigured)
    }

    func testScopesAreDeduplicatedAndBlankRemoved() {
        let config = NASSourceConfig(host: "h", port: 1, username: "u",
                                    scopes: ["/docker", "", "/docker", "/home"])
        XCTAssertEqual(config.scopes, ["/docker", "/home"], "重复与空值都不该进入配置")
    }

    func testLegacySingleScopeInitializerStillWorks() {

        let config = NASSourceConfig(host: "192.0.2.96", port: 5001, username: "u", scope: "/示例共享")
        XCTAssertEqual(config.scopes, ["/示例共享"])
        XCTAssertTrue(config.isSearchConfigured)
    }

    func testLocatorAcceptsAnySelectedShare() throws {
        let config = NASSourceConfig(host: "192.0.2.88", port: 5003, username: "u",
                                    scopes: ["/示例共享", "/docker", "/home"])
        let locator = NASSearchProvider(bridge: NoopBridge(), config: config, port: 5003).locatorSnapshot
        for path in ["/示例共享/a.xlsx", "/docker/compose.yml", "/home/b.md"] {
            XCTAssertTrue(locator.contains(path: path), "应接受已勾选的 \(path)")
        }
        for path in ["/photo/a.jpg", "/示例共享X/a", "/video/b.mp4"] {
            XCTAssertFalse(locator.contains(path: path), "未勾选的 \(path) 不该被接受")
        }
    }

    func testOwningRootAndShareResolveCorrectlyPerPath() throws {
        let config = NASSourceConfig(host: "192.0.2.88", port: 5003, username: "u",
                                    scopes: ["/示例共享", "/docker"])
        let locator = NASSearchProvider(bridge: NoopBridge(), config: config, port: 5003).locatorSnapshot

        XCTAssertEqual(locator.owningRoot(path: "/示例共享/质量/a.xlsx"), "/示例共享")
        XCTAssertEqual(locator.owningShare(root: "/示例共享"), "示例共享")
        XCTAssertEqual(locator.owningRoot(path: "/docker/b/Dockerfile"), "/docker")
        XCTAssertEqual(locator.owningShare(root: "/docker"), "docker")
    }

    func testTraversalInAnySelectedShareIsRejected() async throws {
        let config = NASSourceConfig(host: "192.0.2.88", port: 5003, username: "u",
                                    scopes: ["/示例共享", "/docker"])
        let provider = NASSearchProvider(bridge: NoopBridge(), config: config, port: 5003)
        let locator = provider.locatorSnapshot

        for path in ["/示例共享/../../etc/passwd", "/docker/../../etc/passwd", "/示例共享/.."] {
            let row = SearchResult(id: "x", name: "b", relativePath: path,
                                   sourceID: locator.sourceID, sourceName: "NAS",
                                   kind: "file", size: nil, localURL: nil)
            do { _ = try await provider.verifiedFileURLWithoutMounting(row); XCTFail("不该接受 \(path)") }
            catch {  }
        }
    }

    func testEmptyScopesMeansNotSearchConfigured() {
        let config = NASSourceConfig(host: "192.0.2.88", port: 5003, username: "u", scopes: [])
        XCTAssertTrue(config.isConnectConfigured)
        XCTAssertFalse(config.isSearchConfigured, "没勾选位置时不能算可搜索")
    }

    func testScopesRoundTripThroughJSON() throws {
        let original = NASSourceConfig(id: "s1", host: "192.0.2.88", port: 5003, username: "u",
                                      scopes: ["/示例共享", "/docker"])
        let data = try JSONEncoder().encode([original])
        let decoded = try JSONDecoder().decode([NASSourceConfig].self, from: data)
        XCTAssertEqual(decoded, [original], "多位置配置必须能原样持久化")
    }
}

@MainActor
final class SecureFieldEchoTests: XCTestCase {

    func testNeverWritesBackWhileTyping() {

        XCTAssertFalse(SecureFieldEcho.shouldWrite(fieldValue: "ab", boundValue: "a", isEditing: true))

        XCTAssertFalse(SecureFieldEcho.shouldWrite(fieldValue: "a", boundValue: "abc", isEditing: true))
    }

    func testWritesExternalChangesWhenNotEditing() {

        XCTAssertTrue(SecureFieldEcho.shouldWrite(fieldValue: "abc", boundValue: "", isEditing: false))
        XCTAssertTrue(SecureFieldEcho.shouldWrite(fieldValue: "", boundValue: "abc", isEditing: false))
    }

    func testSkipsRedundantWrite() {

        XCTAssertFalse(SecureFieldEcho.shouldWrite(fieldValue: "abc", boundValue: "abc", isEditing: false))
        XCTAssertFalse(SecureFieldEcho.shouldWrite(fieldValue: "", boundValue: "", isEditing: false))
    }

    func testTypingFullPasswordIsNeverTruncated() {
        let password = "correct-horse-Battery9!"
        var fieldValue = ""
        var staleBinding = ""

        for character in password {
            fieldValue.append(character)

            if SecureFieldEcho.shouldWrite(fieldValue: fieldValue,
                                           boundValue: staleBinding,
                                           isEditing: true) {
                XCTFail("编辑中回写会把刚输入的字符吃掉：\(fieldValue)")
            }

            if !SecureFieldEcho.shouldWrite(fieldValue: fieldValue,
                                            boundValue: staleBinding,
                                            isEditing: true) {
                staleBinding = fieldValue
            }
        }
        XCTAssertEqual(staleBinding, password, "逐字符输入应完整累积，不能被截短")
    }
}

@MainActor
final class SourceReadinessTests: XCTestCase {

    private func provider(_ bridge: ScriptedBridge,
                          scopes: [String]) -> NASSearchProvider {
        NASSearchProvider(bridge: bridge,
                          config: NASSourceConfig(host: "192.0.2.96", port: 5001,
                                                   username: "nasuser", scopes: scopes),
                          port: 5001)
    }

    func testLoginAloneDoesNotMakeSourceReady() async throws {
        let bridge = ScriptedBridge()
        bridge.responses["login"] = ["event": "authState", "state": "authenticated", "isManager": false]
        let subject = provider(bridge, scopes: [])

        try await subject.login(account: "nasuser", password: "p")

        XCTAssertFalse(subject.ready, "只完成身份校验还不算就绪——范围尚未绑定")
    }

    func testScopeReadyFromCoreMeansReady() async throws {
        let bridge = ScriptedBridge()
        bridge.responses["login"] = ["event": "authState", "state": "scopeReady", "isManager": false]
        let subject = provider(bridge, scopes: ["/示例共享"])

        try await subject.login(account: "nasuser", password: "p")

        XCTAssertTrue(subject.ready, "核心确认了范围才可就绪")
    }

    func testBecomesReadyAfterScopesAreBound() async throws {
        let bridge = ScriptedBridge()
        bridge.responses["login"] = ["event": "authState", "state": "authenticated", "isManager": false]
        bridge.responses["selectScope"] = ["event": "scopeState", "state": "scopeReady",
                                          "scopes": ["/示例共享", "/docker"]]
        let subject = provider(bridge, scopes: [])

        try await subject.login(account: "nasuser", password: "p")
        XCTAssertFalse(subject.ready)
        let bound = try await subject.selectScopes(["/示例共享", "/docker"])

        XCTAssertTrue(bound)
        XCTAssertTrue(subject.ready, "范围绑定成功后必须就绪")
        XCTAssertEqual(subject.config.scopes, ["/示例共享", "/docker"])
    }

    func testConfiguredScopeWithoutCoreBindingIsNotReady() async throws {
        let bridge = ScriptedBridge()
        bridge.responses["login"] = ["event": "authState", "state": "authenticated", "isManager": false]

        let subject = provider(bridge, scopes: ["/示例共享"])

        try await subject.login(account: "nasuser", password: "p")

        XCTAssertFalse(subject.ready,
                       "读 Swift 侧配置会误判就绪——必须读核心确认过的范围")
    }

    func testDisconnectClearsReadiness() async throws {
        let bridge = ScriptedBridge()
        bridge.responses["login"] = ["event": "authState", "state": "authenticated", "isManager": false]
        bridge.responses["selectScope"] = ["event": "scopeState", "state": "scopeReady", "scopes": ["/示例共享"]]
        let subject = provider(bridge, scopes: [])
        try await subject.login(account: "nasuser", password: "p")
        _ = try await subject.selectScopes(["/示例共享"])
        XCTAssertTrue(subject.ready)

        await subject.disconnect()

        XCTAssertFalse(subject.ready, "断开后不再声称就绪")
    }
}

@MainActor
final class SearchSessionMemoryTests: XCTestCase {

    private let now = Date()

    func testKeepsResultsWithinThirtySeconds() {
        let hiddenAt = now.addingTimeInterval(-29)
        XCTAssertTrue(SearchSessionMemory.isWithinMemoryWindow(hiddenAt: hiddenAt, now: now))
        XCTAssertTrue(SearchSessionMemory.shouldRestore(hiddenAt: hiddenAt, hasQuery: true,
                                                       resultsAreValid: true, now: now))
    }

    func testForgetsAfterThirtySeconds() {
        let hiddenAt = now.addingTimeInterval(-31)
        XCTAssertFalse(SearchSessionMemory.isWithinMemoryWindow(hiddenAt: hiddenAt, now: now))
        XCTAssertFalse(SearchSessionMemory.shouldRestore(hiddenAt: hiddenAt, hasQuery: true,
                                                        resultsAreValid: true, now: now))
    }

    func testBoundaryIsInclusive() {

        XCTAssertTrue(SearchSessionMemory.isWithinMemoryWindow(
            hiddenAt: now.addingTimeInterval(-SearchSessionMemory.windowSeconds), now: now))
    }

    func testNoHiddenTimestampMeansNothingToRestore() {
        XCTAssertFalse(SearchSessionMemory.isWithinMemoryWindow(hiddenAt: nil, now: now))
        XCTAssertFalse(SearchSessionMemory.shouldRestore(hiddenAt: nil, hasQuery: true,
                                                         resultsAreValid: true, now: now))
    }

    func testStaleResultsAreNeverRestored() {
        let hiddenAt = now.addingTimeInterval(-5)
        XCTAssertFalse(SearchSessionMemory.shouldRestore(hiddenAt: hiddenAt, hasQuery: true,
                                                         resultsAreValid: false, now: now),
                       "结果已过期时必须重新搜索，而不是显示旧结果")
    }

    func testEmptyQueryIsNeverRestored() {
        let hiddenAt = now.addingTimeInterval(-5)
        XCTAssertFalse(SearchSessionMemory.shouldRestore(hiddenAt: hiddenAt, hasQuery: false,
                                                         resultsAreValid: true, now: now))
    }

    func testClockGoingBackwardsKeepsResults() {
        let hiddenAt = now.addingTimeInterval(60)
        XCTAssertTrue(SearchSessionMemory.isWithinMemoryWindow(hiddenAt: hiddenAt, now: now))
    }

    func testWindowIsThirtySeconds() {
        XCTAssertEqual(SearchSessionMemory.windowSeconds, 30)
    }
}

@MainActor
final class ConnectButtonStateTests: XCTestCase {

    private func canConnect(busy: Bool = false, host: String = "192.0.2.96", hasPort: Bool = true,
                            username: String = "fixture-user", typed: Bool = true,
                            stored: Bool = false) -> Bool {
        ConnectButtonState.canConnect(busy: busy, host: host, hasPort: hasPort,
                                      username: username, hasTypedPassword: typed,
                                      hasStoredPassword: stored)
    }

    func testFullyFilledCanConnect() {
        XCTAssertTrue(canConnect())
    }

    func testStoredPasswordAloneIsEnough() {
        XCTAssertTrue(canConnect(typed: false, stored: true))
    }

    func testBusyBlocksConnect() {
        XCTAssertFalse(canConnect(busy: true))
        XCTAssertFalse(canConnect(busy: true, stored: true))
    }

    func testEachMissingFieldBlocks() {
        XCTAssertFalse(canConnect(host: ""), "没地址不能连")
        XCTAssertFalse(canConnect(hasPort: false), "没端口不能连")
        XCTAssertFalse(canConnect(username: ""), "没账号不能连")
        XCTAssertFalse(canConnect(username: "   "), "只有空格等于没填")
        XCTAssertFalse(canConnect(typed: false, stored: false), "既没输入也没存密码不能连")
    }

    func testDisabledReasonNamesTheMissingThing() {
        func reason(host: String = "192.0.2.96", hasPort: Bool = true, username: String = "fixture-user",
                    typed: Bool = false, stored: Bool = false) -> String? {
            ConnectButtonState.disabledReason(busy: false, host: host, hasPort: hasPort,
                                              username: username, hasTypedPassword: typed,
                                              hasStoredPassword: stored)
        }
        XCTAssertEqual(reason(host: ""), "请填写 NAS 地址")
        XCTAssertEqual(reason(hasPort: false), ConnectButtonState.disabledReason(
            busy: false, host: "192.0.2.96", hasPort: false, username: "fixture-user",
            hasTypedPassword: true, hasStoredPassword: false))
        XCTAssertNotNil(reason(hasPort: false))
        XCTAssertEqual(reason(username: ""), "请填写 NAS 账号")
        XCTAssertEqual(reason(), "请输入密码")

        XCTAssertNil(reason(typed: true))
        XCTAssertNil(reason(stored: true))
    }

    func testBusyNeedsNoExplanation() {
        XCTAssertNil(ConnectButtonState.disabledReason(busy: true, host: "", hasPort: false,
                                                        username: "", hasTypedPassword: false,
                                                        hasStoredPassword: false))
    }

    func testReasonPresenceMatchesCanConnect() {
        let cases: [(Bool, Bool, Bool, Bool, Bool)] = [

            (false, true, true, true, true),
            (false, false, true, true, true),
            (false, true, false, true, true),
            (false, true, true, false, true),
            (false, true, true, true, false),
            (true, true, true, true, true),
        ]
        for (busy, host, hasPort, username, typed) in cases {
            let can = ConnectButtonState.canConnect(busy: busy, host: host ? "192.0.2.96" : "",
                                                    hasPort: hasPort, username: username ? "fixture-user" : "",
                                                    hasTypedPassword: typed, hasStoredPassword: false)
            let reason = ConnectButtonState.disabledReason(busy: busy, host: host ? "192.0.2.96" : "",
                                                           hasPort: hasPort, username: username ? "fixture-user" : "",
                                                           hasTypedPassword: typed, hasStoredPassword: false)
            if can {
                XCTAssertNil(reason, "能点就不该说缺东西（host=\(host) port=\(hasPort) user=\(username) typed=\(typed)）")
            } else if !busy {
                XCTAssertNotNil(reason, "不能点必须说明原因（busy=\(busy) host=\(host) port=\(hasPort) user=\(username) typed=\(typed)）")
            }
        }
    }

    func testCredentialFreeBrandCanConnectWithEmptyAccountAndPassword() {
        XCTAssertTrue(ConnectButtonState.canConnect(busy: false, host: "192.0.2.96",
                                                    hasPort: true, username: "",
                                                    hasTypedPassword: false, hasStoredPassword: false,
                                                    requiresCredential: false),
                      "空账号空密码也必须能点——它要的是授权，不是密码")
        XCTAssertNil(ConnectButtonState.disabledReason(busy: false, host: "192.0.2.96",
                                                        hasPort: true, username: "",
                                                        hasTypedPassword: false, hasStoredPassword: false,
                                                        requiresCredential: false),
                     "不需要凭据时不该报「请填写账号」")

        XCTAssertFalse(ConnectButtonState.canConnect(busy: false, host: "",
                                                     hasPort: true, username: "",
                                                     hasTypedPassword: false, hasStoredPassword: false,
                                                     requiresCredential: false))
    }

    func testDefaultStillRequiresCredential() {
        XCTAssertFalse(ConnectButtonState.canConnect(busy: false, host: "192.0.2.96",
                                                     hasPort: true, username: "",
                                                     hasTypedPassword: false, hasStoredPassword: false),
                       "默认必须要求凭据，否则账密品牌的按钮会被放开")
    }

    func testOnlyFnOSLogsInThroughBrowserAuthorization() {
        XCTAssertEqual(NASSourceConfig.Vendor.fnos.loginMethod, .browserAuthorization)
        for vendor in NASSourceConfig.Vendor.allCases where vendor != .fnos {
            XCTAssertEqual(vendor.loginMethod, .accountPassword,
                           "\(vendor.title) 仍是账号密码登录")
            XCTAssertTrue(vendor.requiresAccountPassword)
        }
        XCTAssertFalse(NASSourceConfig.Vendor.fnos.requiresAccountPassword)
    }

    func testSaveBlockerRequiresAccountOnlyForAccountPasswordVendors() {

        let fnos = NASSourceConfig(vendor: .fnos, host: "192.0.2.2:5666", username: "")
        XCTAssertNil(fnos.saveBlockingReason, "飞牛走授权，不该要求 NAS 账号")

        var noHost = fnos
        noHost.host = ""
        XCTAssertEqual(noHost.saveBlockingReason, "请填写 NAS 地址")

        let messy = NASSourceConfig(vendor: .fnos, host: "http://192.0.2.2:5666/")
        XCTAssertNil(messy.saveBlockingReason, "normalizeHost 之后主机名非空，不该报地址")

        let synology = NASSourceConfig(vendor: .synology, host: "192.0.2.96:5001", username: "")
        XCTAssertEqual(synology.saveBlockingReason, "请填写 NAS 账号")
        let filled = NASSourceConfig(vendor: .synology, host: "192.0.2.96:5001",
                                     username: "fixture-user")
        XCTAssertNil(filled.saveBlockingReason)
    }
}

@MainActor
final class PlainHTTPProtocolTests: XCTestCase {

    private func config(vendor: NASSourceConfig.Vendor, usePlainHTTP: Bool?) -> NASSourceConfig {
        var c = NASSourceConfig(id: "nas_test", name: "测试", vendor: vendor,
                                host: "192.0.2.2", port: 5005, username: "fixture-user",
                                scopes: ["/team"])
        c.usePlainHTTP = usePlainHTTP
        return c
    }

    func testVendorDefaultsMatchRealDeviceLayouts() {

        XCTAssertTrue(NASSourceConfig.Vendor.qnap.defaultInsecureHTTP)
        XCTAssertTrue(NASSourceConfig.Vendor.fnos.defaultInsecureHTTP)
        XCTAssertTrue(NASSourceConfig.Vendor.ugreen.defaultInsecureHTTP)

        XCTAssertFalse(NASSourceConfig.Vendor.synology.defaultInsecureHTTP)
        XCTAssertFalse(NASSourceConfig.Vendor.webdav.defaultInsecureHTTP)
    }

    func testUnsetPlainHTTPFollowsVendorDefault() {
        XCTAssertFalse(config(vendor: .webdav, usePlainHTTP: nil).usesPlainHTTP,
                       "WebDAV 未显式选择时应走 https")
        XCTAssertTrue(config(vendor: .fnos, usePlainHTTP: nil).usesPlainHTTP,
                      "飞牛未显式选择时应走明文 http")

        XCTAssertTrue(config(vendor: .webdav, usePlainHTTP: true).usesPlainHTTP)
        XCTAssertFalse(config(vendor: .fnos, usePlainHTTP: false).usesPlainHTTP)
    }

    func testVerifiedPlainHTTPWebDAVDeviceIsActuallyReachable() async throws {
        let bridge = CapturingBridge()
        let provider = NASSearchProvider(bridge: bridge,
                                         config: config(vendor: .webdav, usePlainHTTP: true),
                                         port: 5005)
        XCTAssertEqual(provider.endpoint, "http://192.0.2.2:5005",
                       "真机 5005 是明文 HTTP，不能按 https 发")

        try await provider.discover()
        XCTAssertEqual(bridge.lastFields["endpoint"] as? String, "http://192.0.2.2:5005")
        XCTAssertEqual(bridge.lastFields["allowInsecureHTTP"] as? Bool, true,
                       "要让核心显式放行明文，而不是让它默默降级")
        XCTAssertEqual(bridge.lastFields["vendor"] as? String, "webdav")

        XCTAssertEqual((bridge.lastFields["trust"] as? [String: Any])?["mode"] as? String, "system")
    }

    func testWebDAVStaysHTTPSWhenUserDoesNotOptIn() async throws {
        let bridge = CapturingBridge()
        let provider = NASSearchProvider(bridge: bridge,
                                         config: config(vendor: .webdav, usePlainHTTP: nil),
                                         port: 5005)
        XCTAssertEqual(provider.endpoint, "https://192.0.2.2:5005")
        try await provider.discover()
        XCTAssertEqual(bridge.lastFields["allowInsecureHTTP"] as? Bool, false)
    }

    func testPlainHTTPIsNeverImpliedForOtherwiseSecureSource() {

        XCTAssertFalse(config(vendor: .webdav, usePlainHTTP: nil).usesPlainHTTP)
        XCTAssertFalse(config(vendor: .synology, usePlainHTTP: nil).usesPlainHTTP)
    }

    func testSynologyIsNotOfferedAPlainHTTPChoice() {
        XCTAssertFalse(NASSourceConfig.Vendor.synology.allowsPlainHTTPChoice,
                       "群晖走证书固定，核心的 SourceEndpoint 只接受 https —— "
                       + "给了开关就是一个必然失败的选项")
        for vendor in [NASSourceConfig.Vendor.qnap, .ugreen, .fnos, .webdav] {
            XCTAssertTrue(vendor.allowsPlainHTTPChoice, "\(vendor.rawValue) 需要协议选择")
        }
    }

    func testSwitchingVendorResetsTheProtocolChoice() {

        var c = config(vendor: .fnos, usePlainHTTP: true)
        XCTAssertTrue(c.usesPlainHTTP)
        c.adoptVendor(.webdav)
        XCTAssertNil(c.usePlainHTTP, "换品牌后显式选择必须清回默认")
        XCTAssertFalse(c.usesPlainHTTP, "WebDAV 要落回 https")

        var d = config(vendor: .webdav, usePlainHTTP: false)
        d.adoptVendor(.fnos)
        XCTAssertNil(d.usePlainHTTP)
        XCTAssertTrue(d.usesPlainHTTP, "飞牛要落回明文")
        XCTAssertEqual(d.vendor, .fnos)
    }

    func testSwitchingVendorToSynologyLeavesNoUnsafeExplicitValue() {

        var c = config(vendor: .fnos, usePlainHTTP: true)
        c.adoptVendor(.synology)
        XCTAssertNil(c.usePlainHTTP)
        XCTAssertFalse(c.usesPlainHTTP)
    }

    func testSwitchingVendorClearsAddressAndAccount() {

        var c = config(vendor: .webdav, usePlainHTTP: nil)
        c.host = "openlist.example.net"
        c.port = 443
        c.username = "demo_user"
        c.basePath = "/dav"
        c.adoptVendor(.ugreen)
        XCTAssertEqual(c.host, "", "地址必须清空")
        XCTAssertEqual(c.port, 0, "端口必须清空")
        XCTAssertEqual(c.username, "", "账号必须清空")
        XCTAssertNil(c.basePath)
        XCTAssertEqual(c.vendor, .ugreen)
    }

    func testProtocolChoiceSurvivesJSONRoundTrip() throws {

        let fnosJSON = try JSONEncoder().encode(config(vendor: .fnos, usePlainHTTP: nil))
        XCTAssertFalse(String(decoding: fnosJSON, as: UTF8.self).contains("usePlainHTTP"),
                       "未选择时不该写出这个键（旧配置就是这么存的）")
        let decoded = try JSONDecoder().decode(NASSourceConfig.self, from: fnosJSON)
        XCTAssertNil(decoded.usePlainHTTP, "键缺失就是「未选择」，不能解成 false")
        XCTAssertTrue(decoded.usesPlainHTTP, "飞牛要落回明文")

        let saved = try JSONEncoder().encode(config(vendor: .webdav, usePlainHTTP: true))
        XCTAssertTrue(String(decoding: saved, as: UTF8.self).contains("usePlainHTTP"))
        let restored = try JSONDecoder().decode(NASSourceConfig.self, from: saved)
        XCTAssertEqual(restored.usePlainHTTP, true, "显式选择必须能存下来")
        XCTAssertTrue(restored.usesPlainHTTP)
    }
}

@MainActor
final class WebDAVBasePathTests: XCTestCase {

    private func webdav(host: String = "192.0.2.2", port: Int = 5005,
                        basePath: String? = nil) -> NASSourceConfig {
        NASSourceConfig(id: "nas_dav", name: "Alist", vendor: .webdav, host: host, port: port,
                        username: "admin", scopes: ["/team"], basePath: basePath)
    }

    func testParsesThePathFormsUsersActuallyType() {

        XCTAssertEqual(BasePathField.parse("/dav"), "/dav")
        XCTAssertEqual(BasePathField.parse("/remote.php/dav"), "/remote.php/dav")

        XCTAssertEqual(BasePathField.parse("dav"), "/dav")
        XCTAssertEqual(BasePathField.parse("  /dav  "), "/dav", "两端空白应被忽略")

        XCTAssertEqual(BasePathField.parse("http://192.0.2.2:5244/dav"), "/dav")
        XCTAssertEqual(BasePathField.parse("https://nas.example/remote.php/dav/"), "/remote.php/dav")

        XCTAssertEqual(BasePathField.parse("/dav?token=abc"), "/dav")
        XCTAssertEqual(BasePathField.parse("/dav#anchor"), "/dav")

        XCTAssertEqual(BasePathField.parse("//dav//photos/"), "/dav/photos")
    }

    func testEmptyInputsMeanTheSiteRoot() {

        XCTAssertNil(BasePathField.parse(""))
        XCTAssertNil(BasePathField.parse("   "))
        XCTAssertNil(BasePathField.parse("/"), "只有一个斜杠等于没填")
        XCTAssertNil(BasePathField.parse("http://nas.example"), "整条 URL 里没有路径")
        XCTAssertEqual(BasePathField.text(for: nil), "", "没填时输入框应为空，让占位提示生效")
        XCTAssertEqual(BasePathField.text(for: "/dav"), "/dav")
    }

    func testDotSegmentsAreDroppedInsteadOfResolvedUpwards() {

        XCTAssertEqual(BasePathField.parse("/dav/../x"), "/dav/x", "不能因为 .. 就退到上一层")
        XCTAssertEqual(BasePathField.parse("/../../etc"), "/etc", "不能越过根")
        XCTAssertEqual(BasePathField.parse("/./dav"), "/dav")
        XCTAssertNil(BasePathField.parse("/.."), "全部段都被丢掉时等于没填")
    }

    func testBasePathIsSentToTheCoreInTheEndpoint() async throws {
        let bridge = CapturingBridge()
        let provider = NASSearchProvider(bridge: bridge, config: webdav(basePath: "/dav"), port: 5005)

        var config = provider.config
        config.usePlainHTTP = true
        provider.updateConfig(config)

        XCTAssertEqual(provider.endpoint, "http://192.0.2.2:5005/dav",
                       "端点必须带上路径，否则连到站点根")

        try await provider.discover()
        XCTAssertEqual(bridge.lastFields["endpoint"] as? String, "http://192.0.2.2:5005/dav")
    }

    func testEmptyBasePathKeepsTheEndpointAtTheSiteRoot() {
        let provider = NASSearchProvider(bridge: CapturingBridge(), config: webdav(), port: 5005)
        XCTAssertEqual(provider.endpoint, "https://192.0.2.2:5005",
                       "没填路径时地址不能多出斜杠或空段")
        let slash = NASSearchProvider(bridge: CapturingBridge(), config: webdav(basePath: "/"), port: 5005)
        XCTAssertEqual(slash.endpoint, "https://192.0.2.2:5005", "只填一个 / 等于没填")
    }

    func testOnlyWebDAVOffersAPathField() {
        XCTAssertTrue(NASSourceConfig.Vendor.webdav.allowsBasePath)
        for vendor in [NASSourceConfig.Vendor.synology, .qnap, .ugreen, .fnos] {
            XCTAssertFalse(vendor.allowsBasePath,
                           "\(vendor.rawValue) 的管理口端点由固件固定，给路径框只会让用户填错")
        }
    }

    func testBasePathIsIgnoredForVendorsThatDoNotOfferIt() {

        var config = NASSourceConfig(id: "nas_syn", name: "群晖", vendor: .synology,
                                     host: "192.0.2.96", port: 5001, username: "u",
                                     scopes: ["/share"], basePath: "/dav")
        XCTAssertEqual(config.effectiveBasePath, "")
        config.adoptVendor(.webdav)
        XCTAssertEqual(config.basePath, nil, "换品牌必须清掉路径")
        XCTAssertEqual(config.effectiveBasePath, "")
    }

    func testSwitchingVendorResetsThePath() {
        var config = webdav(basePath: "/dav")
        XCTAssertEqual(config.effectiveBasePath, "/dav")
        config.adoptVendor(.fnos)
        XCTAssertNil(config.basePath)
        XCTAssertEqual(config.effectiveBasePath, "")
        config.adoptVendor(.webdav)
        XCTAssertNil(config.basePath, "换回来也不该残留旧的路径")
    }

    func testPastedURLMovesItsPathIntoBasePath() {
        var config = webdav(host: "http://192.0.2.2:5244/dav")
        config.normalizeHost()
        XCTAssertEqual(config.hostName, "192.0.2.2", "主机里不能残留路径")
        XCTAssertEqual(config.port, 5244, "端口要从地址里搬过来")
        XCTAssertEqual(config.basePath, "/dav", "路径不能被悄悄丢掉")
        XCTAssertEqual(config.effectiveBasePath, "/dav")
    }

    func testPastedURLForOtherVendorsDoesNotInventABasePath() {
        var config = NASSourceConfig(id: "nas_syn", name: "群晖", vendor: .synology,
                                     host: "https://192.0.2.96:5001/whatever",
                                     port: 0, username: "u")
        config.normalizeHost()
        XCTAssertEqual(config.hostName, "192.0.2.96")
        XCTAssertEqual(config.port, 5001)
        XCTAssertNil(config.basePath, "不提供路径选择的品牌不该凭空多出一个字段")
    }

    func testLegacyConfigWithoutBasePathDecodesToNil() throws {

        var source = webdav()
        source.basePath = nil
        let data = try JSONEncoder().encode(source)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("basePath"),
                       "没填就不该出现在 JSON 里")
        let restored = try JSONDecoder().decode(NASSourceConfig.self, from: data)
        XCTAssertNil(restored.basePath)

        let saved = try JSONEncoder().encode(webdav(basePath: "/remote.php/dav"))
        let decoded = try JSONDecoder().decode(NASSourceConfig.self, from: saved)
        XCTAssertEqual(decoded.basePath, "/remote.php/dav")
        XCTAssertEqual(decoded.effectiveBasePath, "/remote.php/dav")
    }
}

final class VendorServiceHintTests: XCTestCase {
    func testEveryVendorExplainsWhatToFillIn() {
        for vendor in NASSourceConfig.Vendor.allCases {
            XCTAssertFalse(vendor.serviceHint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                           "\(vendor.rawValue) 缺少选型指引")
        }
    }

    func testFnOSHintPointsAtWebDAVForFileService() {
        let hint = NASSourceConfig.Vendor.fnos.serviceHint
        XCTAssertTrue(hint.contains("管理口"), "必须点明这一项走的是管理口：\(hint)")
        XCTAssertTrue(hint.contains("WebDAV"), "必须告诉用户文件服务该选 WebDAV：\(hint)")
        XCTAssertTrue(hint.contains("5666"), "管理口端口是真机探测过的，应写出来：\(hint)")
    }

    func testWebDAVHintWarnsAboutPlainHTTP() {
        let hint = NASSourceConfig.Vendor.webdav.serviceHint
        XCTAssertTrue(hint.contains("明文"), "必须提醒多数 WebDAV 只有明文 HTTP：\(hint)")
    }

    func testOnlyWebDAVVendorIsDescribedAsAFileService() {

        for vendor in NASSourceConfig.Vendor.allCases where vendor != .webdav {
            XCTAssertFalse(vendor.serviceHint.contains("下面的「路径」"),
                           "\(vendor.rawValue) 不该引导用户去填路径")
        }
    }
}

final class VendorConnectionFooterTests: XCTestCase {
    func testEveryVendorHasAFooter() {
        for vendor in NASSourceConfig.Vendor.allCases {
            XCTAssertFalse(vendor.connectionFooter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                           "\(vendor.rawValue) 缺少连接信息页脚")
        }
    }

    func testOnlySynologyMentionsTheDiskStationPort() {
        for vendor in NASSourceConfig.Vendor.allCases where vendor != .synology {
            XCTAssertFalse(vendor.connectionFooter.contains("5001"),
                           "\(vendor.rawValue) 的页脚不该提群晖的 5001：\(vendor.connectionFooter)")
        }
        XCTAssertTrue(NASSourceConfig.Vendor.synology.connectionFooter.contains("5001"),
                      "群晖这一项应当写出常见端口 5001")
    }

    func testOpenListFooterTalksAboutTheSiteNotADSMManagementPage() {
        let footer = NASSourceConfig.Vendor.openlist.connectionFooter
        XCTAssertTrue(footer.contains("OpenList"), "必须点明是 OpenList 网站：\(footer)")
        XCTAssertTrue(footer.contains("5244"), "OpenList 默认端口是 5244，应写出来：\(footer)")
        XCTAssertFalse(footer.contains("群晖"), "不该出现别的品牌名：\(footer)")
        XCTAssertFalse(footer.contains("DSM"), "不该把 OpenList 用户指去 DSM：\(footer)")
        XCTAssertFalse(footer.contains("NAS 管理页面"), "OpenList 没有「NAS 管理页面」这个东西：\(footer)")
    }
}

final class CoreFailureErrorTests: XCTestCase {
    func testErrorDescriptionStaysTheKind() {
        let error = FlashFindError.coreFailure(kind: "AuthenticationFailed",
                                               reason: "无法连接 WebDAV 服务（TLS 握手失败）",
                                               apiCode: 401)
        XCTAssertEqual(error.errorDescription, "AuthenticationFailed")
        XCTAssertEqual(error.coreReason, "无法连接 WebDAV 服务（TLS 握手失败）")
        XCTAssertEqual(error.coreApiCode, 401)
    }

    func testPlainMessageHasNoCoreReason() {
        let error = FlashFindError.message("UnknownSource")
        XCTAssertEqual(error.errorDescription, "UnknownSource")
        XCTAssertNil(error.coreReason, "没有核心原因时界面应退回按 kind 生成文案")
        XCTAssertNil(error.coreApiCode)
    }
}
