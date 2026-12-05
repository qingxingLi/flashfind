import XCTest
@testable import FlashFindCore

final class MCPStdioTests: XCTestCase {

    func testStdoutCarriesOnlyProtocolFrames() throws {
        let run = try runHelper(with: [
            #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"tests","version":"0"}}}"#,
            #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#,
            #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#,
            #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"locate","arguments":{"query":"年度报告"}}}"#,
        ], expectingResponses: 3)

        XCTAssertFalse(run.lines.isEmpty, "一条 stdout 都没收到（进程起不来？）")

        var byID: [Int: [String: Any]] = [:]
        for line in run.lines {
            let data = Data(line.utf8)
            guard let parsed = try? JSONSerialization.jsonObject(with: data),
                  let object = parsed as? [String: Any] else {
                return XCTFail("stdout 出现非 JSON 的一行：\(line)")
            }
            XCTAssertEqual(object["jsonrpc"] as? String, "2.0", "不是 JSON-RPC 报文：\(line)")
            if let id = object["id"] as? Int { byID[id] = object }
        }

        let initialized = try XCTUnwrap(byID[1]?["result"] as? [String: Any], "initialize 没有回音")
        XCTAssertEqual(initialized["protocolVersion"] as? String, "2025-06-18",
                       "客户端报的是 SDK 支持的版本，应当原样协商回去")
        let serverInfo = try XCTUnwrap(initialized["serverInfo"] as? [String: Any])
        XCTAssertEqual(serverInfo["name"] as? String, MCPHandler.serverName)
        let capabilities = try XCTUnwrap(initialized["capabilities"] as? [String: Any])
        XCTAssertNotNil(capabilities["tools"], "没声明 tools 能力，客户端不会显示任何 Tool")

        let listed = try XCTUnwrap(byID[2]?["result"] as? [String: Any], "tools/list 没有回音")
        let tools = try XCTUnwrap(listed["tools"] as? [[String: Any]])
        XCTAssertEqual(tools.compactMap { $0["name"] as? String }, ToolCatalog.all.map(\.name))

        let called = try XCTUnwrap(byID[3]?["result"] as? [String: Any], "tools/call 没有回音")
        XCTAssertEqual(called["isError"] as? Bool, true, "空执行端不可能成功")
        let content = try XCTUnwrap((called["content"] as? [[String: Any]])?.first)
        let body = try XCTUnwrap(content["text"] as? String)
        let parsed = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any])
        XCTAssertEqual(parsed["code"] as? String, "flashfind_app_unavailable",
                       "权威端不可达时必须如实说「闪寻没在跑」，不是空结果，也不是 mcp_disabled")

        let stderrLines = run.stderr.split(separator: "\n").filter { !$0.isEmpty }
        XCTAssertLessThanOrEqual(stderrLines.count, 3,
                                 "stderr 超过 3 行了：\(run.stderr)")
        XCTAssertFalse(run.stderr.contains("jsonrpc"),
                       "协议报文跑到 stderr 去了")
    }

    func testStartupWritesNothingButTheResponse() throws {
        let run = try runHelper(with: [
            #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"tests","version":"0"}}}"#,
        ], expectingResponses: 1)

        XCTAssertEqual(run.lines.count, 1, "一次请求只许一行响应，多出来的是日志：\(run.lines)")
    }

    func testCodexShapeInitializeIsAccepted() throws {
        let run = try runHelper(with: [
            #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{"experimental":{"codex/auth-change":{}},"elicitation":{"form":{},"url":{}}},"clientInfo":{"name":"codex-mcp-client","title":"Codex","version":"0.163.0-alpha.11"}}}"#,
            #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#,
            #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#,
        ], expectingResponses: 2)

        let parsed = try run.lines.map { line -> [String: Any] in
            let object = try JSONSerialization.jsonObject(with: Data(line.utf8))
            return try XCTUnwrap(object as? [String: Any], "stdout 出现非 JSON 的一行：\(line)")
        }
        let initialize = try XCTUnwrap(parsed.first { $0["id"] as? Int == 1 })
        XCTAssertNil(initialize["error"],
                     "Codex 形态的 initialize 被拒了：\(initialize["error"] ?? [:])")
        let result = try XCTUnwrap(initialize["result"] as? [String: Any], "没有 result")
        let serverInfo = try XCTUnwrap(result["serverInfo"] as? [String: Any])

        XCTAssertEqual(serverInfo["version"] as? String, try packagingVersion())

        let listed = try XCTUnwrap(parsed.first { $0["id"] as? Int == 2 }?["result"] as? [String: Any])
        XCTAssertEqual((listed["tools"] as? [[String: Any]])?.count, 6,
                       "握上手之后必须能列出六个 Tool")
    }

    private struct Run {
        let lines: [String]
        let stderr: String
        let status: Int32
    }

    private struct HelperMissing: Error, CustomStringConvertible {
        let searched: [String]
        var description: String {
            "找不到已构建的 FlashFindMCP（找过：\(searched.joined(separator: "、"))）。"
            + "先跑 `swift build --product FlashFindMCP`，或设 FLASHFIND_MCP_BINARY 指过去。"
        }
    }

    private func runHelper(with requests: [String], expectingResponses expected: Int) throws -> Run {
        let binary = try builtHelper()
        let process = Process()
        process.executableURL = binary

        process.environment = ProcessInfo.processInfo.environment.merging(
            ["FF_AUTHORITY_SOCKET": uniqueMissingSocketPath()]) { _, new in new }

        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        try process.run()

        let stdoutBox = BufferBox()
        let stderrBox = BufferBox()
        drain(stdoutPipe.fileHandleForReading, into: stdoutBox)
        drain(stderrPipe.fileHandleForReading, into: stderrBox)

        for request in requests {
            stdinPipe.fileHandleForWriting.write(Data((request + "\n").utf8))
        }

        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline, stdoutBox.lines.count < expected {
            Thread.sleep(forTimeInterval: 0.02)
        }

        try? stdinPipe.fileHandleForWriting.close()

        let exitDeadline = Date().addingTimeInterval(3)
        while Date() < exitDeadline, process.isRunning {
            Thread.sleep(forTimeInterval: 0.02)
        }
        if process.isRunning { process.terminate() }
        process.waitUntilExit()

        let settle = Date().addingTimeInterval(2)
        while Date() < settle, !stdoutBox.finished {
            Thread.sleep(forTimeInterval: 0.02)
        }

        return Run(lines: stdoutBox.lines,
                   stderr: stderrBox.text,
                   status: process.terminationStatus)
    }

    private func drain(_ handle: FileHandle, into box: BufferBox) {
        DispatchQueue.global().async {
            while true {
                let chunk = handle.availableData
                if chunk.isEmpty { break }
                box.append(chunk)
            }
            box.finish()
        }
    }

    private final class BufferBox: @unchecked Sendable {
        private let lock = NSLock()
        private var buffer = Data()
        private var isFinished = false

        func append(_ chunk: Data) {
            lock.lock()
            buffer.append(chunk)
            lock.unlock()
        }

        func finish() {
            lock.lock()
            isFinished = true
            lock.unlock()
        }

        var finished: Bool {
            lock.lock()
            defer { lock.unlock() }
            return isFinished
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

    private func uniqueMissingSocketPath() -> String {
        "/tmp/ff-no-app-\(UUID().uuidString.prefix(8))/mcp.sock"
    }

    private func packagingVersion() throws -> String {
        let client = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let plist = client.appendingPathComponent("Resources/Packaging/Info.plist")
        let data = try Data(contentsOf: plist)
        let parsed = try XCTUnwrap(
            try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        return try XCTUnwrap(parsed["CFBundleShortVersionString"] as? String,
                             "Info.plist 缺 CFBundleShortVersionString")
    }

    private func builtHelper() throws -> URL {
        if let override = ProcessInfo.processInfo.environment["FLASHFIND_MCP_BINARY"],
           !override.isEmpty {
            let url = URL(fileURLWithPath: override)
            if FileManager.default.isExecutableFile(atPath: url.path) { return url }
            throw HelperMissing(searched: [url.path])
        }

        let client = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let build = client.appendingPathComponent(".build")

        var candidates = [build.appendingPathComponent("debug/FlashFindMCP")]
        if let entries = try? FileManager.default.contentsOfDirectory(
            at: build, includingPropertiesForKeys: nil) {

            for entry in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
            where entry.pathExtension.isEmpty {
                candidates.append(entry.appendingPathComponent("debug/FlashFindMCP"))
            }
        }

        for candidate in candidates where FileManager.default.isExecutableFile(atPath: candidate.path) {
            return candidate
        }
        throw HelperMissing(searched: candidates.map(\.path))
    }
}
