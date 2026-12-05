import XCTest
@testable import FlashFindCore

final class MCPBoundaryTests: XCTestCase {

    private var clientRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func swiftFiles(in directory: String) throws -> [URL] {
        let root = clientRoot.appendingPathComponent(directory)
        guard let walker = FileManager.default.enumerator(at: root,
                                                          includingPropertiesForKeys: nil) else {
            return []
        }
        var files: [URL] = []
        for case let url as URL in walker where url.pathExtension == "swift" {
            files.append(url)
        }
        return files.sorted { $0.path < $1.path }
    }

    private func codeOnly(_ source: String) -> String {
        source.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
    }

    private func code(at url: URL) throws -> String {
        codeOnly(try String(contentsOf: url, encoding: .utf8))
    }

    private func code(of relativePath: String) throws -> String {
        try code(at: clientRoot.appendingPathComponent(relativePath))
    }

    private func sources(in directory: String) throws -> [(path: String, code: String)] {
        try swiftFiles(in: directory).map { url in
            let relative = url.path.replacingOccurrences(of: clientRoot.path + "/", with: "")
            return (relative, try code(at: url))
        }
    }

    func testScanActuallyReadsTheSources() throws {
        let core = try sources(in: "Sources/FlashFindCore")
        let helper = try sources(in: "Sources/FlashFindMCP")

        XCTAssertGreaterThan(core.count, 40, "Core 的源码没扫全")
        XCTAssertEqual(helper.count, 1, "FlashFindMCP 目前只有一个 main.swift")
        XCTAssertGreaterThan(core.map(\.code.count).reduce(0, +), 50_000, "读到的是空壳")
    }

    func testTheSDKIsImportedInExactlyThreeFiles() throws {
        var importers: [String] = []
        for (path, code) in try sources(in: "Sources") {
            let importsSDK = code.split(separator: "\n").contains {
                $0.trimmingCharacters(in: .whitespaces) == "import MCP"
            }
            if importsSDK { importers.append(path) }
        }

        XCTAssertEqual(importers.sorted(),
                       ["Sources/FlashFindCore/MCP/MCPHandler.swift",
                        "Sources/FlashFindCore/MCP/SanitizingTransport.swift",
                        "Sources/FlashFindMCP/main.swift"],
                       "SDK 被拿到了别的文件里：\(importers)")
    }

    func testBusinessLayersDoNotKnowTheSDK() throws {
        let files = ["Sources/FlashFindCore/ToolSchema.swift",
                     "Sources/FlashFindCore/ToolRouter.swift",
                     "Sources/FlashFindCore/PermissionPolicy.swift",
                     "Sources/FlashFindCore/MCP/AuthorityLink.swift"]

        for path in files {
            let text = try code(of: path)
            XCTAssertFalse(text.isEmpty, "没读到 \(path)，这条断言会假绿")
            for marker in ["import MCP", "ListTools", "CallTool", "MCPError", "jsonrpc"] {
                XCTAssertFalse(text.contains(marker),
                               "\(path) 里出现了 SDK/协议痕迹「\(marker)」")
            }
        }
    }

    func testTheRouterNeverSpeaksJSONRPC() throws {
        for (path, text) in try sources(in: "Sources/FlashFindCore") {
            guard !path.hasSuffix("MCP/MCPHandler.swift") else { continue }
            for code in ["-32601", "-32602", "-32603", "-32700"] {
                XCTAssertFalse(text.contains(code), "\(path) 里出现了 JSON-RPC 错误号 \(code)")
            }
        }
    }

    func testProtocolVersionIsNeverHardcoded() throws {
        let pattern = try NSRegularExpression(pattern: #"\b20\d\d-\d\d-\d\d\b"#)
        for directory in ["Sources/FlashFindCore", "Sources/FlashFindMCP"] {
            for (path, text) in try sources(in: directory) {
                let range = NSRange(text.startIndex..., in: text)
                let hits = pattern.matches(in: text, range: range).count
                XCTAssertEqual(hits, 0,
                               "\(path) 里手写了协议版本日期字面量——它只能来自 SDK 的 Version")
            }
        }
    }

    func testTheHelperWritesNothingButProtocolToStdout() throws {
        let forbidden = ["print(", "debugPrint(", "dump(", "FileHandle.standardOutput",
                         "standardOutput", "stdout", "fputs("]
        for (path, text) in try sources(in: "Sources/FlashFindMCP") {
            for marker in forbidden {
                XCTAssertFalse(text.contains(marker),
                               "\(path) 里出现了往 stdout 写的入口「\(marker)」——"
                               + "stdout 只归 SDK 的 stdio transport")
            }
        }

        let main = try code(of: "Sources/FlashFindMCP/main.swift")
        XCTAssertTrue(main.contains("FileHandle.standardError"),
                      "启动诊断应当写 stderr（§8.3）")
    }

    func testHandlerCarriesNoSecondSchema() throws {
        let text = try code(of: "Sources/FlashFindCore/MCP/MCPHandler.swift")

        XCTAssertTrue(text.contains("ToolCatalog.all"),
                      "tools/list 必须从 ToolCatalog 生成，不能另写一份")
        for marker in ["ToolSchema(", "ToolParameter(", "LimitRange("] {
            XCTAssertFalse(text.contains(marker),
                           "handler 里出现了「\(marker)」——schema 的第二份副本就是这么长出来的")
        }
    }

    func testHelperSourcesDoNotReferencePermissionOrRouting() throws {
        var files = try sources(in: "Sources/FlashFindMCP")
        files.append(("Sources/FlashFindCore/MCP/MCPHandler.swift",
                      try code(of: "Sources/FlashFindCore/MCP/MCPHandler.swift")))

        XCTAssertTrue(files.contains { $0.code.contains("UnixSocketAuthorityLink") },
                      "没读到 helper 的装配文件，这条断言会假绿")

        let forbidden = ["PermissionPolicy", "PermissionFacts", "PermissionDecision",
                         "AIAccessStore", "AIAccessSettings", "UserDefaults",
                         "ClientPreferences", "ToolRouter", "AuthorizationScope",
                         "AuthorityRequest", "ToolCall"]
        for (path, text) in files {
            XCTAssertFalse(text.isEmpty, "没读到 \(path)，这条断言会假绿")
            for marker in forbidden {
                XCTAssertFalse(text.contains(marker),
                               "\(path) 里出现了「\(marker)」——权限判定与工具语义只能在 App authority 里")
            }
        }
    }

    func testAuthorityWireHasNoFactsOperation() throws {
        let wire = try code(of: "Sources/FlashFindCore/MCP/AuthorityWire.swift")
        XCTAssertFalse(wire.contains("\"facts\""), "报文层出现了 facts 操作")
        XCTAssertFalse(wire.contains("case facts"), "报文层出现了 facts 操作")
        XCTAssertFalse(AuthorityWire.Operation.allCases.contains { $0.rawValue == "facts" },
                       "Operation 里出现了 facts")
    }

    func testWireCarriesNoAuthorizationScope() throws {
        let wire = try code(of: "Sources/FlashFindCore/MCP/AuthorityWire.swift")
        XCTAssertFalse(wire.contains("AuthorizationScope"),
                       "报文层出现了授权范围类型：scope 只能在 App authority 里产生")
        XCTAssertFalse(wire.contains("scope"),
                       "报文层还在提「scope」——那是 App 内部的概念，不该出现在线上")

        let service = try code(of: "Sources/FlashFindCore/MCP/AuthorityService.swift")
        XCTAssertFalse(service.contains("sourceIDs"),
                       "AuthorityJob 还在跨进程传授权范围（sourceIDs）")
    }

    func testOperationSetEqualsSixToolsPlusPing() {
        let expected = Set(ToolCatalog.all.map(\.name))
            .union([AuthorityWire.Operation.ping.rawValue])
        XCTAssertEqual(Set(AuthorityWire.Operation.allCases.map(\.rawValue)), expected,
                       "线上 op 集合与 ToolCatalog 分叉了")
        XCTAssertEqual(ToolCatalog.all.count, 6)
    }

    func testAuthoritySmokeIsNotAProduct() throws {
        let manifest = try code(of: "Package.swift")
        let products = try bracketedBlock(in: manifest, anchor: "products: [")
        XCTAssertFalse(products.contains("AuthoritySmoke"),
                       "开发期工具进了 products：它会变成被签名的产品的一部分")

        XCTAssertTrue(manifest.contains(#"executableTarget(name: "AuthoritySmoke""#),
                      "AuthoritySmoke 应当仍以开发期 target 存在（Phase 6.1 的跨进程冒烟入口）")
    }

    func testTheAcceptedSocketSuppressesSIGPIPEToo() throws {
        let listener = try code(of: "Sources/FlashFindCore/MCP/AuthorityListener.swift")
        let body = try braceBalancedBlock(in: listener, anchor: "private func acceptPending()")

        guard let accept = body.range(of: "accept(listenFD") else {
            return XCTFail("acceptPending 里没有 accept(listenFD)：这条断言会假绿")
        }
        guard let suppress = body.range(of: "UnixSocket.suppressSIGPIPE(client)") else {
            return XCTFail("accepted fd 没有关 SIGPIPE：客户端提前断开就会打死 App")
        }
        guard let handoff = body.range(of: "connectionQueue.async") else {
            return XCTFail("acceptPending 里没有把连接交给后台队列：这条断言会假绿")
        }
        XCTAssertLessThan(accept.lowerBound, suppress.lowerBound,
                          "必须先 accept 拿到 fd，再给它设选项")
        XCTAssertLessThan(suppress.lowerBound, handoff.lowerBound,
                          "设选项必须发生在交给后台队列之前——serve 里马上就要用它写回包")
    }

    func testTheBlockingRoundTripIsNotParkedOnACooperativeThread() throws {
        let link = try code(of: "Sources/FlashFindCore/MCP/UnixSocketAuthorityLink.swift")
        let body = try braceBalancedBlock(in: link, anchor: "public func call(tool: String")

        XCTAssertFalse(body.contains("Task.detached"),
                       """
                       阻塞读又回到了 Task.detached 上。协作线程池宽度≈核心数且不允许阻塞，
                       并发一多就会把服务端的业务 Task 饿死（CI 三核必红，本机十核看不出来）。
                       阻塞 I/O 要放到 GCD 队列：它允许 overcommit，也不参与协作池。
                       """)
        guard body.range(of: "Self.ioQueue.async") != nil else {
            return XCTFail("call 没有把往返派到 ioQueue：这条断言会假绿")
        }

        guard let queue = link.range(of: "private static let ioQueue = DispatchQueue(") else {
            return XCTFail("找不到 ioQueue 的定义：这条断言会假绿")
        }
        let definition = String(link[queue.lowerBound...].prefix(240))
        XCTAssertTrue(definition.contains("attributes: .concurrent"),
                      "ioQueue 必须声明 .concurrent，否则并发请求会被排成一队")
    }

    func testPackagingScriptDoesNotCopyDevTools() throws {
        let url = clientRoot.appendingPathComponent("scripts/build_trial.py")
        let script = try String(contentsOf: url, encoding: .utf8)
        XCTAssertGreaterThan(script.count, 2_000, "没读到打包脚本，这条断言会假绿")
        for marker in ["AuthoritySmoke", "DevTools"] {
            XCTAssertFalse(script.contains(marker),
                           "打包脚本里出现了「\(marker)」：开发期工具不许进 .app")
        }
    }

    func testPackagingScriptSignsHelperBeforeTheApp() throws {
        let script = try String(contentsOf: clientRoot.appendingPathComponent("scripts/build_trial.py"),
                                encoding: .utf8)
        guard let helper = script.range(of: "run(sign_arguments(helpers / HELPER_NAME), 'sign-helper')") else {
            return XCTFail("打包脚本里没有单独签 Helper 的那一步：Helper 要么没签，要么被别的步骤顺手带过")
        }
        guard let app = script.range(of: "run(sign_arguments(app), 'sign')") else {
            return XCTFail("打包脚本里没有签主 App 的那一步")
        }
        XCTAssertLessThan(helper.lowerBound, app.lowerBound,
                          "必须先签 Helper 再签主 App：反过来的话 App 的封存记的是旧 Helper")
    }

    private func bracketedBlock(in text: String, anchor: String) throws -> String {
        guard let start = text.range(of: anchor) else {
            throw BlockNotFound(anchor: anchor)
        }
        guard let block = balancedSlice(text[start.lowerBound...], open: "[", close: "]") else {
            throw BlockNotFound(anchor: anchor)
        }
        return block
    }

    private func braceBalancedBlock(in text: String, anchor: String) throws -> String {
        guard let hit = text.range(of: anchor) else {
            throw BlockNotFound(anchor: anchor)
        }
        guard let open = text[hit.upperBound...].firstIndex(of: "{") else {
            throw BlockNotFound(anchor: anchor)
        }
        guard let block = balancedSlice(text[open...], open: "{", close: "}") else {
            throw BlockNotFound(anchor: anchor)
        }
        return block
    }

    private func balancedSlice(_ text: Substring, open: Character, close: Character) -> String? {
        var depth = 0
        var inString = false
        var escaped = false
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            if inString {
                if escaped { escaped = false }
                else if character == "\\" { escaped = true }
                else if character == "\"" { inString = false }
            } else if character == "\"" {
                inString = true
            } else if character == open {
                depth += 1
            } else if character == close {
                depth -= 1
                if depth == 0 { return String(text[text.startIndex...index]) }
            }
            index = text.index(after: index)
        }
        return nil
    }

    private struct BlockNotFound: Error, CustomStringConvertible {
        let anchor: String
        var description: String { "找不到配平的块：\(anchor)" }
    }
}
