import Foundation
import Logging
import MCP
import XCTest
@testable import FlashFindCore

final class ClientCapabilitySanitizerTests: XCTestCase {

    private static let codexInitialize = Data(#"""
    {"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{"experimental":{"codex/auth-change":{}},"elicitation":{"form":{},"url":{}}},"clientInfo":{"name":"codex-mcp-client","title":"Codex","version":"0.163.0-alpha.11"}}}
    """#.utf8)

    private func params(_ data: Data) throws -> Initialize.Parameters {
        let frame = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let raw = try XCTUnwrap(frame["params"])
        let encoded = try JSONSerialization.data(withJSONObject: raw)
        return try JSONDecoder().decode(Initialize.Parameters.self, from: encoded)
    }

    func testCodexInitializeFailsWithoutTheSanitizer() throws {
        XCTAssertThrowsError(try params(Self.codexInitialize)) { error in
            XCTAssertTrue(error is DecodingError,
                          "期望解码失败（experimental 的值是对象，SDK 期待字符串），实际：\(error)")
        }
    }

    func testCodexInitializeDecodesAfterSanitizing() throws {
        let sanitized = ClientCapabilitySanitizer.sanitize(Self.codexInitialize)
        let decoded = try params(sanitized)

        XCTAssertEqual(decoded.protocolVersion, "2025-06-18")
        XCTAssertEqual(decoded.clientInfo.name, "codex-mcp-client")
        XCTAssertEqual(decoded.clientInfo.version, "0.163.0-alpha.11")
        XCTAssertNil(decoded.capabilities.experimental,
                     "experimental 里只有对象值，应当整键删除")
        XCTAssertNotNil(decoded.capabilities.elicitation,
                        "elicitation 被顺手删掉了：清洗范围溢出了")
    }

    func testMessageThatIsNotInitializeIsReturnedByteIdentical() {
        let raw = Data(#"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"locate","arguments":{"query":"x"}}}"#.utf8)
        XCTAssertEqual(ClientCapabilitySanitizer.sanitize(raw), raw)
    }

    func testStringValuedExperimentalIsLeftByteIdentical() {
        let raw = Data(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{"experimental":{"a":"b"}},"clientInfo":{"name":"n","version":"1"}}}"#.utf8)
        XCTAssertEqual(ClientCapabilitySanitizer.sanitize(raw), raw,
                       "合规客户端的字节不该被重编码")
    }

    func testMissingCapabilitiesIsReturnedByteIdentical() {
        let raw = Data(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","clientInfo":{"name":"n","version":"1"}}}"#.utf8)
        XCTAssertEqual(ClientCapabilitySanitizer.sanitize(raw), raw)
    }

    func testMissingExperimentalIsReturnedByteIdentical() {
        let raw = Data(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"capabilities":{"roots":{"listChanged":true}}}}"#.utf8)
        XCTAssertEqual(ClientCapabilitySanitizer.sanitize(raw), raw)
    }

    func testMalformedJSONIsReturnedByteIdentical() {
        let raw = Data("not json at all\n".utf8)
        XCTAssertEqual(ClientCapabilitySanitizer.sanitize(raw), raw,
                       "畸形报文原样交给 SDK 去报错，清洗层不猜")
    }

    func testMixedExperimentalKeepsStringEntriesOnly() throws {
        let raw = Data(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"capabilities":{"experimental":{"keep":"v","drop":{"x":1},"num":3}}}}"#.utf8)
        let decoded = try params(ClientCapabilitySanitizer.sanitize(raw))
        let kept = try XCTUnwrap(decoded.capabilities.experimental)
        XCTAssertEqual(kept, ["keep": "v"], "非字符串值必须被丢掉，字符串条目必须留住")
    }

    func testNonObjectExperimentalIsDroppedEntirely() throws {
        for shape in [#""experimental":"x""#, #""experimental":[1,2]"#, #""experimental":null"#] {
            let raw = Data((#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"capabilities":{"# + shape + #"}}}"#).utf8)
            let decoded = try params(ClientCapabilitySanitizer.sanitize(raw))
            XCTAssertNil(decoded.capabilities.experimental, "\(shape) 应当被整键删除")
        }
    }

    func testTrailingNewlineIsPreserved() {
        let withoutNewline = ClientCapabilitySanitizer.sanitize(Self.codexInitialize)
        let withNewline = ClientCapabilitySanitizer.sanitize(Self.codexInitialize + Data([0x0A]))
        XCTAssertNotEqual(withoutNewline.last, 0x0A)
        XCTAssertEqual(withNewline.last, 0x0A)
    }

    func testSanitizingTransportRewritesIncomingInitialize() async throws {
        let inner = StubTransport(chunks: [Self.codexInitialize])
        let transport = SanitizingTransport(wrapping: inner)
        var received: [Data] = []
        for try await chunk in await transport.receive() {
            received.append(chunk)
        }
        XCTAssertEqual(received.count, 1)
        XCTAssertNoThrow(try params(try XCTUnwrap(received.first)),
                         "receive() 出口没洗，说明包装层没接上")
        let outbound = await inner.sentData
        XCTAssertEqual(outbound, [], "入站清洗不该改动出站字节")
    }

    func testSanitizingTransportForwardsOutboundVerbatim() async throws {
        let inner = StubTransport(chunks: [])
        let transport = SanitizingTransport(wrapping: inner)
        let payload = Data(#"{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":"2025-06-18"}}"#.utf8)
        try await transport.send(payload)
        let outbound = await inner.sentData
        XCTAssertEqual(outbound, [payload])
    }
}

private actor StubTransport: Transport {
    nonisolated let logger = Logger(label: "flashfind.tests.transport")
    private let chunks: [Data]
    private(set) var sentData: [Data] = []

    init(chunks: [Data]) {
        self.chunks = chunks
    }

    func connect() async throws {}
    func disconnect() async {}

    func send(_ data: Data) async throws {
        sentData.append(data)
    }

    func receive() -> AsyncThrowingStream<Data, Swift.Error> {
        let chunks = self.chunks
        return AsyncThrowingStream { continuation in
            for chunk in chunks { continuation.yield(chunk) }
            continuation.finish()
        }
    }
}
