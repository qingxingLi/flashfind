import Foundation
import FlashFindCore
import MCP

func note(_ line: String) {
    FileHandle.standardError.write(Data(("flashfind-mcp: " + line + "\n").utf8))
}

let socketPath: String = {
    #if DEBUG
    if let override = ProcessInfo.processInfo.environment["FF_AUTHORITY_SOCKET"],
       !override.isEmpty {
        return override
    }
    #endif
    return AuthoritySocketPath.current
}()

let history = HistoryContextSource()

let handler = MCPHandler(link: UnixSocketAuthorityLink(path: socketPath), history: history)

let server = Server(name: MCPHandler.serverName,
                    version: MCPHandler.serverVersion,
                    instructions: MCPHandler.instructions,
                    capabilities: .init(tools: .init(listChanged: false)))

await server.withMethodHandler(ListTools.self) { _ in handler.listTools() }
await server.withMethodHandler(CallTool.self) { parameters in
    await handler.callTool(parameters)
}

let transport = SanitizingTransport(wrapping: StdioTransport())

note("starting \(MCPHandler.serverName) \(MCPHandler.serverVersion) over stdio")

do {
    try await server.start(transport: transport, initializeHook: { info, _ in
        handler.noteClient(name: info.name, version: info.version)
    })
    await server.waitUntilCompleted()
} catch {
    note("stdio transport failed: \(error)")
    exit(1)
}
