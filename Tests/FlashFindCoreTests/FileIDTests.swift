import XCTest
@testable import FlashFindCore

final class FileIDTests: XCTestCase {

    private let sourceID = "src_nas_work"

    private let path = "示例目录/年度报告.xlsx"

    func testMakeProducesPrefixAndThirtyTwoLowercaseHex() throws {
        let id = try FileID.make(sourceID: sourceID, canonicalRelativePath: path)

        XCTAssertTrue(id.value.hasPrefix("ff1_"), "前缀只有一份定义：FileID.prefix")
        XCTAssertEqual(id.value.count, 36, "`ff1_` + 32 位 hex")
        let hex = id.value.dropFirst(4)
        XCTAssertEqual(hex.count, 32)
        XCTAssertTrue(hex.allSatisfy { $0.isHexDigit && !$0.isUppercase },
                      "必须是小写 hex：`ff1_AAAA…` 与 `ff1_aaaa…` 不能是两个 id")
        XCTAssertEqual(id.description, id.value, "线上形态就是 value 本身")
        XCTAssertEqual(id.value, FileID.prefix + String(id.value.dropFirst(FileID.prefix.count)),
                       "prefix 常量与真实前缀不一致")
    }

    func testTheSameSourceAndPathAlwaysProduceTheSameID() throws {
        let a = try FileID.make(sourceID: sourceID, canonicalRelativePath: path)
        let b = try FileID.make(sourceID: sourceID, canonicalRelativePath: path)
        XCTAssertEqual(a, b)
    }

    func testTheSourceIsPartOfTheIdentity() throws {
        let a = try FileID.make(sourceID: "src_nas_a", canonicalRelativePath: path)
        let b = try FileID.make(sourceID: "src_nas_b", canonicalRelativePath: path)
        XCTAssertNotEqual(a, b, "同名文件在不同来源上必须是两个 id")
    }

    func testThePathIsPartOfTheIdentity() throws {
        let a = try FileID.make(sourceID: sourceID, canonicalRelativePath: "a/report.pdf")
        let b = try FileID.make(sourceID: sourceID, canonicalRelativePath: "b/report.pdf")
        XCTAssertNotEqual(a, b)
    }

    func testCaseIsNotFolded() throws {
        let upper = try FileID.make(sourceID: sourceID, canonicalRelativePath: "Docs/Report.pdf")
        let lower = try FileID.make(sourceID: sourceID, canonicalRelativePath: "Docs/report.pdf")
        XCTAssertNotEqual(upper, lower, "大小写折叠会把大小写敏感来源上的两个文件合成一个")
    }

    func testComposedAndDecomposedFormsProduceTheSameID() throws {
        let composed = try FileID.make(sourceID: "local_mac",
                                       canonicalRelativePath: "Docs/caf\u{00E9}.txt")
        let decomposed = try FileID.make(sourceID: "local_mac",
                                         canonicalRelativePath: "Docs/cafe\u{0301}.txt")
        XCTAssertEqual(composed, decomposed, "NFC / NFD 必须归一到同一个 id")
        XCTAssertEqual(composed.value, "ff1_9e034b622f87e4b62d8668dfa04528ef",
                       "归一化后应当命中 NFC 那条 golden")
    }

    func testUnsafePathsAreRejected() {
        let bad = ["",
                   "/Users/someone/secret.pdf",
                   "/",
                   "a//b",
                   "a/./b",
                   "a/../b",
                   "../escape.pdf",
                   "a/b/",
                   "a\u{0}b"]
        for path in bad {
            XCTAssertThrowsError(try FileID.make(sourceID: sourceID, canonicalRelativePath: path),
                                 "不安全的路径被生成了 id：\(path)") { error in
                XCTAssertEqual(error as? FileID.MakeError, .unsafePath, "错的拒绝理由：\(path)")
            }
        }
    }

    func testUnusableSourceIDsAreRejected() {
        let bad = ["", "src\u{1F}nas", "src\nnas", "src\u{0}nas"]
        for id in bad {
            XCTAssertThrowsError(try FileID.make(sourceID: id, canonicalRelativePath: path),
                                 "不可用的来源 id 被接受：\(String(reflecting: id))") { error in
                XCTAssertEqual(error as? FileID.MakeError, .unusableSourceID)
            }
        }
    }

    func testParseAcceptsWhatMakeProduces() throws {
        let id = try FileID.make(sourceID: sourceID, canonicalRelativePath: path)
        let parsed = FileID.parse(id.value)
        XCTAssertEqual(parsed, id, "自己生成的 id 必须能被自己解析（否则 get_metadata 必然失败）")
    }

    func testParseRejectsEverythingElse() {
        let bad = ["",
                   "report.pdf",
                   "/Users/someone/secret.pdf",
                   "ff1_",
                   "ff1_" + String(repeating: "a", count: 31),
                   "ff1_" + String(repeating: "a", count: 33),
                   "ff1_" + String(repeating: "A", count: 32),
                   "ff1_" + String(repeating: "z", count: 32),
                   "ff2_" + String(repeating: "a", count: 32),
                   " ff1_" + String(repeating: "a", count: 32),
                   "ff1_" + String(repeating: "a", count: 32) + "\n"]
        for value in bad {
            XCTAssertNil(FileID.parse(value), "非法 id 被解析成功：\(String(reflecting: value))")
        }
    }

    func testParseDoesNotTrim() {
        let id = "ff1_" + String(repeating: "a", count: 32)
        XCTAssertNotNil(FileID.parse(id))
        XCTAssertNil(FileID.parse(" " + id))
        XCTAssertNil(FileID.parse(id + " "))
    }

    func testGoldenIDsPinTheHashRule() throws {
        XCTAssertEqual(try FileID.make(sourceID: "src_nas_work",
                                       canonicalRelativePath: "示例目录/年度报告.xlsx").value,
                       "ff1_2b0f43c14f47954bf14a55de12e4bb21")
        XCTAssertEqual(try FileID.make(sourceID: "local_mac",
                                       canonicalRelativePath: "Downloads/report.pdf").value,
                       "ff1_964aa26b4cc9b742e08df4c3ad2f8780")
        XCTAssertEqual(try FileID.make(sourceID: "local_mac",
                                       canonicalRelativePath: "downloads/report.pdf").value,
                       "ff1_5ca1d69bbe14a6242676741f0634622d")
    }

    func testPreimageIsTheDocumentedByteSequence() {
        let preimage = FileID.preimage(sourceID: "local_mac", canonicalPath: "Docs/caf\u{00E9}.txt")
        let expected = Data("local_mac".utf8)
            + Data([0x1F])
            + Data("path:".utf8)
            + Data("Docs/caf\u{00E9}.txt".utf8)
        XCTAssertEqual([UInt8](preimage), [UInt8](expected))
    }

    func testTheSeparatorIsUnitSeparator() {
        let preimage = FileID.preimage(sourceID: "a", canonicalPath: "b")
        XCTAssertEqual([UInt8](preimage), Array("a".utf8) + [0x1F] + Array("path:b".utf8))
        XCTAssertEqual(FileID.separator, 0x1F)
    }

    func testTheFormatLiteralLivesInExactlyOneSourceFile() throws {
        let hits = try sourceFiles(under: "Sources").filter { $0.code.contains("ff1_") }
        XCTAssertEqual(hits.map(\.path), ["Sources/FlashFindCore/FileID.swift"],
                       "`ff1_` 出现在多个源文件里：格式被抄了第二份")
    }

    func testTheRouterDoesNotCarryASecondShapeRule() throws {
        let router = try code(of: "Sources/FlashFindCore/ToolRouter.swift")
        for marker in ["isHexDigit", "hasPrefix(\"ff1", "count == 36", "count == 32"] {
            XCTAssertFalse(router.contains(marker),
                           "ToolRouter 里又出现了 `\(marker)`——形状只能由 FileID.parse 判")
        }
        XCTAssertTrue(router.contains("FileID.parse"),
                      "Router 必须用 FileID.parse 校验 file_id")
    }

    private var clientRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func code(of relativePath: String) throws -> String {
        let url = clientRoot.appendingPathComponent(relativePath)
        return try String(contentsOf: url, encoding: .utf8)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
    }

    private func sourceFiles(under directory: String) throws -> [(path: String, code: String)] {
        let root = clientRoot.appendingPathComponent(directory)
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else {
            return []
        }
        var files: [URL] = []
        for case let url as URL in walker where url.pathExtension == "swift" { files.append(url) }
        return try files.sorted { $0.path < $1.path }.map { url in
            let relative = url.path.replacingOccurrences(of: clientRoot.path + "/", with: "")
            return (relative, try code(of: relative))
        }
    }
}
