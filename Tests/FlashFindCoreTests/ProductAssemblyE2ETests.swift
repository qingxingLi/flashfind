import XCTest
import CryptoKit
@testable import FlashFindCore

final class ProductAssemblyE2ETests: XCTestCase {

    private var app: AppRun?
    private var helper: HelperRun?

    override func tearDownWithError() throws {
        helper?.stop()
        helper = nil
        app?.terminate()
        app = nil
    }

    func testTheRealAppServesLocateOverStdioAndRecoversAfterRestart() throws {
        let stage = try makeStage(aiEnabled: true)
        defer { try? FileManager.default.removeItem(at: stage.root) }

        let appRun = try AppRun(launching: stage)
        app = appRun
        XCTAssertTrue(appRun.waitUntilListening(timeout: 30),
                      "真 App 没在临时 socket 上监听。stderr：\n\(appRun.stderrText)")
        XCTAssertTrue(appRun.isRunning, "App 进程已经退出，后面的断言没有意义")

        let helperRun = try HelperRun(binary: try builtProduct("FlashFindMCP"),
                                      socketPath: stage.socketPath)
        helper = helperRun
        let helperPID = helperRun.pid

        let initialized = try helperRun.request("initialize", params: [
            "protocolVersion": "2025-06-18",
            "capabilities": [:] as [String: Any],
            "clientInfo": ["name": "product-e2e", "version": "0"],
        ])
        let initResult = try XCTUnwrap(initialized["result"] as? [String: Any],
                                       "initialize 没有 result：\(initialized)")
        XCTAssertEqual(initResult["protocolVersion"] as? String, "2025-06-18")
        let serverInfo = try XCTUnwrap(initResult["serverInfo"] as? [String: Any])
        XCTAssertEqual(serverInfo["name"] as? String, MCPHandler.serverName)
        let capabilities = try XCTUnwrap(initResult["capabilities"] as? [String: Any])
        XCTAssertNotNil(capabilities["tools"], "没声明 tools 能力")
        try helperRun.notify("notifications/initialized")

        let listed = try helperRun.request("tools/list")
        let listResult = try XCTUnwrap(listed["result"] as? [String: Any])
        let tools = try XCTUnwrap(listResult["tools"] as? [[String: Any]])
        XCTAssertEqual(tools.compactMap { $0["name"] as? String }, ToolCatalog.all.map(\.name),
                       "tools/list 必须恰好是 ToolCatalog 那六个（顺序一致）")
        XCTAssertEqual(ToolCatalog.all.count, 6)

        let sources = try helperRun.toolCall("list_sources", [:])
        XCTAssertFalse(sources.isError, "list_sources 不该失败：\(sources.rawText)")
        let sourceList = try XCTUnwrap(sources.payload["sources"] as? [[String: Any]])
        XCTAssertEqual(sourceList.count, 1, "只授权了 local_mac，不该列出别的：\(sourceList)")
        XCTAssertEqual(sourceList.first?["source_id"] as? String, SearchSource.local.id)
        XCTAssertEqual(sourceList.first?["name"] as? String, SearchSource.local.displayName)

        let located = try helperRun.toolCall("locate", ["query": stage.token,
                                                       "limit": 10])
        XCTAssertFalse(located.isError, "locate 不该失败：\(located.rawText)")
        let hits = try XCTUnwrap(located.payload["results"] as? [[String: Any]],
                                 "locate 没有 results：\(located.payload)")
        XCTAssertEqual(hits.count, 1,
                       "同名文件在授权目录里只有一个；多出来的是越界搜了别处："
                       + "\(hits.map { $0["relative_path"] ?? "?" })")
        XCTAssertEqual(located.payload["truncated"] as? Bool, false)

        let hit = try XCTUnwrap(hits.first)
        XCTAssertEqual(hit["source_id"] as? String, SearchSource.local.id)
        XCTAssertEqual(hit["kind"] as? String, "file")
        let relative = try XCTUnwrap(hit["relative_path"] as? String)
        XCTAssertEqual(relative, stage.expectedRelative,
                       "relative_path 是相对 `/` 的词法路径（local_mac 的口径）")
        XCTAssertFalse(relative.hasPrefix("/"))
        XCTAssertEqual(hit["file_id"] as? String,
                       goldenFileID(sourceID: SearchSource.local.id, relativePath: relative),
                       "file_id 必须等于独立计算的 golden")

        print("PRODUCT-E2E ok · app=real · helper=real · hits=\(hits.count) "
              + "· relative=\(relative) · file_id=\(hit["file_id"] as? String ?? "?")")

        appRun.terminate()
        app = nil
        XCTAssertFalse(appRun.isRunning, "App 没退出")

        let afterQuit = try helperRun.toolCall("locate", ["query": stage.token])
        XCTAssertTrue(afterQuit.isError, "App 不在了就不许假装搜过：\(afterQuit.rawText)")
        XCTAssertEqual(afterQuit.errorCode, UnixSocketAuthorityLink.appUnavailableCode,
                       "App 退出后的错误码必须是 flashfind_app_unavailable，实际：\(afterQuit.rawText)")

        let relaunched = try AppRun(launching: stage)
        app = relaunched
        XCTAssertTrue(relaunched.waitUntilListening(timeout: 30),
                      "App 重启后没重新监听。stderr：\n\(relaunched.stderrText)")
        XCTAssertEqual(helperRun.pid, helperPID, "Helper 不许被重启")

        let recovered = try helperRun.toolCall("locate", ["query": stage.token])
        XCTAssertFalse(recovered.isError, "App 回来后同一个 Helper 必须能恢复：\(recovered.rawText)")
        let recoveredHits = try XCTUnwrap(recovered.payload["results"] as? [[String: Any]])
        XCTAssertEqual(recoveredHits.count, 1, "恢复后应当仍能命中那一个文件：\(recoveredHits)")

        for line in helperRun.stdoutLines {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else {
                return XCTFail("stdout 出现非 JSON 的一行：\(line)")
            }
            XCTAssertEqual(object["jsonrpc"] as? String, "2.0", "不是 JSON-RPC 报文：\(line)")
        }
    }

    func testTheAppItselfReportsDisabledAIAccess() throws {
        let stage = try makeStage(aiEnabled: false)
        defer { try? FileManager.default.removeItem(at: stage.root) }

        let appRun = try AppRun(launching: stage)
        app = appRun
        XCTAssertTrue(appRun.waitUntilListening(timeout: 30),
                      "真 App 没起来。stderr：\n\(appRun.stderrText)")

        let helperRun = try HelperRun(binary: try builtProduct("FlashFindMCP"),
                                      socketPath: stage.socketPath)
        helper = helperRun
        _ = try helperRun.request("initialize", params: [
            "protocolVersion": "2025-06-18",
            "capabilities": [:] as [String: Any],
            "clientInfo": ["name": "product-e2e", "version": "0"],
        ])
        try helperRun.notify("notifications/initialized")

        let call = try helperRun.toolCall("list_sources", [:])
        XCTAssertTrue(call.isError, "AI 关着时不许成功：\(call.rawText)")
        XCTAssertEqual(call.errorCode, PermissionDenial.mcpDisabled.rawValue,
                       "关闭状态必须由 App 判成 mcp_disabled，实际：\(call.rawText)")
    }

    func testTurningOffLocalSearchHidesTheMacWithoutForgettingItsAuthorization() throws {
        let off = try makeStage(aiEnabled: true, localEnabled: false)
        defer { try? FileManager.default.removeItem(at: off.root) }

        let appRun = try AppRun(launching: off)
        app = appRun
        XCTAssertTrue(appRun.waitUntilListening(timeout: 30),
                      "真 App 没起来。stderr：\n\(appRun.stderrText)")

        let helperRun = try HelperRun(binary: try builtProduct("FlashFindMCP"),
                                      socketPath: off.socketPath)
        helper = helperRun
        _ = try helperRun.request("initialize", params: [
            "protocolVersion": "2025-06-18",
            "capabilities": [:] as [String: Any],
            "clientInfo": ["name": "product-e2e", "version": "0"],
        ])
        try helperRun.notify("notifications/initialized")

        let listed = try helperRun.toolCall("list_sources", [:])
        XCTAssertTrue(listed.isError,
                      "本机关着时不该还列出一个搜不了的来源：\(listed.rawText)")
        XCTAssertEqual(listed.errorCode, PermissionDenial.mcpDisabled.rawValue)

        let located = try helperRun.toolCall("locate", ["query": off.token])
        XCTAssertTrue(located.isError, "关掉的来源不许照常搜：\(located.rawText)")
        XCTAssertEqual(located.errorCode, PermissionDenial.mcpDisabled.rawValue,
                       "全局关闭必须压过 AI 授权，实际：\(located.rawText)")

        appRun.terminate()
        app = nil

        let on = try restaged(off, localEnabled: true)
        let relaunched = try AppRun(launching: on)
        app = relaunched
        XCTAssertTrue(relaunched.waitUntilListening(timeout: 30),
                      "App 重启后没重新监听。stderr：\n\(relaunched.stderrText)")

        let back = try helperRun.toolCall("list_sources", [:])
        XCTAssertFalse(back.isError, "开关一打开就该恢复，不该要求重新授权：\(back.rawText)")
        let sources = try XCTUnwrap(back.payload["sources"] as? [[String: Any]])
        XCTAssertEqual(sources.compactMap { $0["source_id"] as? String }, [SearchSource.local.id],
                       "同一份授权下打开开关，本机应当原样回来：\(sources)")
    }

    struct Stage {
        let root: URL
        let socketPath: String
        let cacheDirectory: URL
        let preferencesJSON: String

        let token: String

        let expectedRelative: String
    }

    private func restaged(_ stage: Stage, localEnabled: Bool) throws -> Stage {
        let scope = stage.root.appendingPathComponent("授权目录", isDirectory: true)
        let preferences: [String: Any] = [
            AIAccessStore.enabledKey: true,
            AIAccessStore.sourcesKey: [SearchSource.local.id],
            "ff2.localEnabled": localEnabled,
            "ff2.localSearchMode": LocalSearchMode.selectedFolders.rawValue,
            "ff2.localFolders": [scope.path],
        ]
        let data = try JSONSerialization.data(withJSONObject: preferences)
        return Stage(root: stage.root,
                     socketPath: stage.socketPath,
                     cacheDirectory: stage.cacheDirectory,
                     preferencesJSON: try XCTUnwrap(String(data: data, encoding: .utf8)),
                     token: stage.token,
                     expectedRelative: stage.expectedRelative)
    }

    private func makeStage(aiEnabled: Bool, localEnabled: Bool = true) throws -> Stage {

        let root = URL(fileURLWithPath: "/private/tmp")
            .appendingPathComponent("ff2-product-e2e-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let scope = root.appendingPathComponent("授权目录", isDirectory: true)
        let decoy = root.appendingPathComponent("诱饵目录", isDirectory: true)
        for directory in [scope, decoy] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        let token = "e2e" + UUID().uuidString.prefix(6).lowercased()
        let name = "交付验证-\(token).pdf"
        try Data("scope".utf8).write(to: scope.appendingPathComponent(name))
        try Data("decoy".utf8).write(to: decoy.appendingPathComponent(name))

        let expectedAbsolute = try lexicalPath(ofFileNamed: name, under: scope)

        try makeAppBundle(in: root, from: try builtProduct("FlashFind2App"))

        let cache = root.appendingPathComponent("cache", isDirectory: true)
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)

        let preferences: [String: Any] = [
            AIAccessStore.enabledKey: aiEnabled,
            AIAccessStore.sourcesKey: [SearchSource.local.id],
            "ff2.localEnabled": localEnabled,
            "ff2.localSearchMode": LocalSearchMode.selectedFolders.rawValue,
            "ff2.localFolders": [scope.path],
        ]
        let data = try JSONSerialization.data(withJSONObject: preferences)
        let json = try XCTUnwrap(String(data: data, encoding: .utf8))

        return Stage(root: root,
                     socketPath: root.appendingPathComponent("ipc/mcp.sock").path,
                     cacheDirectory: cache,
                     preferencesJSON: json,
                     token: token,
                     expectedRelative: expectedAbsolute)
    }

    private func lexicalPath(ofFileNamed name: String, under directory: URL) throws -> String {
        let finder = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil)
        while let url = finder?.nextObject() as? URL {
            guard url.lastPathComponent == name else { continue }
            return url.path.split(separator: "/", omittingEmptySubsequences: true)
                .joined(separator: "/").precomposedStringWithCanonicalMapping
        }
        throw StageError.fixtureMissing(name)
    }

    private enum StageError: Error, CustomStringConvertible {
        case fixtureMissing(String)
        case productMissing([String])
        var description: String {
            switch self {
            case .fixtureMissing(let name): return "临时目录里没有 fixture 文件：\(name)"
            case .productMissing(let paths):
                return "找不到已构建的产品可执行文件（找过：\(paths.joined(separator: "、"))）。"
                    + "先跑 `swift build`，或用 FLASHFIND_MCP_BINARY / FLASHFIND_APP_BINARY 指过去。"
            }
        }
    }

    private func makeAppBundle(in root: URL, from executable: URL) throws {
        let contents = root.appendingPathComponent("FlashFind2E2E.app/Contents", isDirectory: true)
        let macos = contents.appendingPathComponent("MacOS", isDirectory: true)
        let resources = contents.appendingPathComponent("Resources", isDirectory: true)
        try FileManager.default.createDirectory(at: macos, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: executable,
                                         to: macos.appendingPathComponent("FlashFind2App"))

        let coreSource = clientRoot.appendingPathComponent("Resources/MyNAS")
        guard FileManager.default.fileExists(atPath: coreSource.appendingPathComponent("bin/mynas-core").path) else {

            throw XCTSkip("""
                没有预编译的 MyNAS 核心：\(coreSource.path)
                它是 build_mynas_resources.py 的产物，源码仓（公开仓）按设计不含。
                要跑这组产品 E2E：先 `python3 scripts/build_mynas_resources.py --output Resources/MyNAS`。
                """)
        }
        try FileManager.default.copyItem(at: coreSource,
                                         to: resources.appendingPathComponent("MyNAS"))

        let plist: [String: Any] = [
            "CFBundleExecutable": "FlashFind2App",
            "CFBundleIdentifier": "com.flashfind.e2e.harness",
            "CFBundleName": "FlashFind2E2E",
            "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": "0.0",
            "CFBundleVersion": "0",
            "LSMinimumSystemVersion": "13.0",
            "LSUIElement": true,
            "NSPrincipalClass": "NSApplication",
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist,
                                                      format: .xml, options: 0)
        try data.write(to: contents.appendingPathComponent("Info.plist"))
    }

    private var clientRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func builtProduct(_ name: String) throws -> URL {
        let overrideKey = name == "FlashFindMCP" ? "FLASHFIND_MCP_BINARY" : "FLASHFIND_APP_BINARY"
        if let override = ProcessInfo.processInfo.environment[overrideKey], !override.isEmpty {
            let url = URL(fileURLWithPath: override)
            if FileManager.default.isExecutableFile(atPath: url.path) { return url }
            throw StageError.productMissing([url.path])
        }

        let build = clientRoot.appendingPathComponent(".build")
        var candidates = [build.appendingPathComponent("debug/\(name)")]
        if let entries = try? FileManager.default.contentsOfDirectory(at: build,
                                                                     includingPropertiesForKeys: nil) {
            for entry in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
            where entry.pathExtension.isEmpty {
                candidates.append(entry.appendingPathComponent("debug/\(name)"))
            }
        }
        for candidate in candidates where FileManager.default.isExecutableFile(atPath: candidate.path) {
            return candidate
        }
        throw StageError.productMissing(candidates.map(\.path))
    }

    private func goldenFileID(sourceID: String, relativePath: String) -> String {
        var preimage = Data(sourceID.utf8)
        preimage.append(0x1F)
        preimage.append(contentsOf: Data("path:".utf8))
        preimage.append(contentsOf: Data(relativePath.precomposedStringWithCanonicalMapping.utf8))
        let digest = SHA256.hash(data: preimage).map { String(format: "%02x", $0) }.joined()
        return "ff1_" + String(digest.prefix(32))
    }
}

private final class AppRun {

    private let process = Process()
    private let errors = TextBox()
    private let socketPath: String

    init(launching stage: ProductAssemblyE2ETests.Stage) throws {
        let executable = stage.root
            .appendingPathComponent("FlashFind2E2E.app/Contents/MacOS/FlashFind2App")
        socketPath = stage.socketPath

        var environment = ProcessInfo.processInfo.environment

        environment["FF_E2E_LAUNCH"] = "1"
        environment["FF_E2E_PREFERENCES"] = stage.preferencesJSON
        environment["FF_E2E_CACHE_DIR"] = stage.cacheDirectory.path
        environment["FF_AUTHORITY_SOCKET"] = stage.socketPath
        process.environment = environment
        process.executableURL = executable

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        drain(stdoutPipe.fileHandleForReading, into: errors)
        drain(stderrPipe.fileHandleForReading, into: errors)
        try process.run()
    }

    var pid: Int32 { process.processIdentifier }
    var isRunning: Bool { process.isRunning }
    var stderrText: String { errors.text }

    func waitUntilListening(timeout: TimeInterval) -> Bool {
        let limits = AuthorityLimits()
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if !process.isRunning { return false }
            if UnixSocketAuthorityLink.ping(path: socketPath, limits: limits) { return true }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return false
    }

    func terminate() {
        guard process.isRunning else { return }
        process.terminate()
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline, process.isRunning {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        process.waitUntilExit()
    }
}

private final class HelperRun {

    struct ToolReply {
        let isError: Bool
        let payload: [String: Any]
        let rawText: String
        var errorCode: String? { payload["code"] as? String }
    }

    private let process = Process()
    private let stdinPipe = Pipe()
    private let stdout = TextBox()
    private let stderr = TextBox()
    private var nextID = 1
    private var readIndex = 0

    init(binary: URL, socketPath: String) throws {
        var environment = ProcessInfo.processInfo.environment

        environment["FF_AUTHORITY_SOCKET"] = socketPath
        process.environment = environment
        process.executableURL = binary

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        try process.run()

        drain(stdoutPipe.fileHandleForReading, into: stdout)
        drain(stderrPipe.fileHandleForReading, into: stderr)
    }

    var pid: Int32 { process.processIdentifier }
    var stdoutLines: [String] { stdout.lines }
    var stderrText: String { stderr.text }

    @discardableResult
    func request(_ method: String, params: [String: Any]? = nil) throws -> [String: Any] {
        let id = nextID
        nextID += 1
        var message: [String: Any] = ["jsonrpc": "2.0", "id": id, "method": method]
        if let params { message["params"] = params }
        try send(message)
        return try waitForResponse(id: id)
    }

    func notify(_ method: String) throws {
        try send(["jsonrpc": "2.0", "method": method])
    }

    func toolCall(_ name: String, _ arguments: [String: Any]) throws -> ToolReply {
        let response = try request("tools/call",
                                   params: ["name": name, "arguments": arguments])
        let result = try XCTUnwrap(response["result"] as? [String: Any],
                                   "tools/call 没有 result：\(response)")
        let content = try XCTUnwrap((result["content"] as? [[String: Any]])?.first)
        let text = try XCTUnwrap(content["text"] as? String)
        let payload = (try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]) ?? [:]
        return ToolReply(isError: result["isError"] as? Bool ?? false,
                         payload: payload,
                         rawText: text)
    }

    private func send(_ message: [String: Any]) throws {
        let data = try JSONSerialization.data(withJSONObject: message)
        var line = data
        line.append(0x0A)
        stdinPipe.fileHandleForWriting.write(line)
    }

    private func waitForResponse(id: Int) throws -> [String: Any] {
        let deadline = Date().addingTimeInterval(30)
        while Date() < deadline {
            let lines = stdout.lines
            while readIndex < lines.count {
                let line = lines[readIndex]
                readIndex += 1
                guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else {
                    throw HelperError.nonJSONLine(line)
                }
                if object["id"] as? Int == id { return object }
            }
            Thread.sleep(forTimeInterval: 0.02)
        }
        throw HelperError.timeout(id: id, stdout: stdout.text, stderr: stderr.text)
    }

    func stop() {
        try? stdinPipe.fileHandleForWriting.close()
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline, process.isRunning {
            Thread.sleep(forTimeInterval: 0.02)
        }
        if process.isRunning { process.terminate() }
        process.waitUntilExit()
    }
}

private enum HelperError: Error, CustomStringConvertible {
    case nonJSONLine(String)
    case timeout(id: Int, stdout: String, stderr: String)

    var description: String {
        switch self {
        case .nonJSONLine(let line):
            return "助手 stdout 出现非 JSON 的一行：\(line)"
        case .timeout(let id, let stdout, let stderr):
            return "等 id=\(id) 的响应超时。\nstdout：\n\(stdout)\nstderr：\n\(stderr)"
        }
    }
}

private final class TextBox: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()

    func append(_ chunk: Data) {
        lock.lock()
        buffer.append(chunk)
        lock.unlock()
    }

    var text: String {
        lock.lock()
        defer { lock.unlock() }
        return String(decoding: buffer, as: UTF8.self)
    }

    var lines: [String] {
        text.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
    }
}

private func drain(_ handle: FileHandle, into box: TextBox) {
    DispatchQueue.global().async {
        while true {
            let chunk = handle.availableData
            if chunk.isEmpty { break }
            box.append(chunk)
        }
    }
}
