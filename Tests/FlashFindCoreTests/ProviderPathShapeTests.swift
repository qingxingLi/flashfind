import XCTest
@testable import FlashFindCore

final class ProviderPathShapeTests: XCTestCase {

    func testTheNineLegalSpellingsConvergeToOnePath() throws {
        let nfc = "TAG/café.txt"
        let nfd = nfc.decomposedStringWithCanonicalMapping

        XCTAssertNotEqual(Array(nfc.utf8), Array(nfd.utf8),
                          "样本本身要先证明 NFC/NFD 不是同一串字节，否则这条用例什么都没测")
        let inputs = ["TAG/café.txt", "TAG/./café.txt", "TAG/sub/../café.txt", "./TAG/café.txt",
                      "/TAG/café.txt", "TAG//café.txt", nfc, nfd, "TAG\\café.txt"]
        let outputs = try Set(inputs.map { Data(try RelativePath.canonical($0).utf8) })
        XCTAssertEqual(outputs.count, 1, "九种拼写没有收敛到同一个路径：\(outputs.map { String(decoding: $0, as: UTF8.self) })")
        XCTAssertEqual(outputs.first, Data(nfc.utf8), "收敛结果必须是 NFC 字节")
    }

    func testTheSevenEscapingFormsAreRejected() {
        let inputs = ["../TAG/x", "../../x", "../../../x", "TAG/../../x",
                      "TAG/../../TAG/x", "TAG/sub/../../../x", ".."]
        for input in inputs {
            XCTAssertThrowsError(try RelativePath.canonical(input), "越界路径被接受了：\(input)") { error in
                XCTAssertEqual(error as? RelativePath.CanonicalError,
                               .escapesSourceRoot(raw: input))
            }
        }
    }

    func testAnEscapingPathNeverCollidesWithARealFileAtTheRoot() throws {
        XCTAssertEqual(try RelativePath.canonical("secret/x"), "secret/x")
        XCTAssertThrowsError(try RelativePath.canonical("../../secret/x"))
    }

    func testPathsThatCanonicaliseToNothingAreRejected() {
        for input in ["", "/", ".", "./", "//", "///"] {
            XCTAssertThrowsError(try RelativePath.canonical(input), "空路径被接受了：\(input)") { error in
                XCTAssertEqual(error as? RelativePath.CanonicalError, .empty(raw: input))
            }
        }
    }

    func testATrailingSlashIsNormalisedRatherThanRejected() throws {
        XCTAssertEqual(try RelativePath.canonical("abc/file.txt/"), "abc/file.txt")
        XCTAssertEqual(try RelativePath.canonical("abc/资料/"), "abc/资料")
    }

    func testEveryCanonicalPathIsSafeForFileID() throws {
        let inputs = ["/Users/someone/Downloads/report.pdf",
                      "/允许共享/中文-1.txt",
                      "abc//file.txt",
                      "abc/./file.txt",
                      "abc/file.txt/",
                      "TAG\\x"]
        for input in inputs {
            let path = try RelativePath.canonical(input)
            XCTAssertTrue(RelativePath.isSafe(path), "规范化输出不是安全相对路径：\(input) → \(path)")
            XCTAssertNoThrow(try FileID.make(sourceID: "local_mac", canonicalRelativePath: path))
        }
    }

    func testTheLocalFolderProviderEmitsAbsolutePaths() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ff-path-\(UUID().uuidString)", isDirectory: true)
        let nested = root.appendingPathComponent("资料", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = nested.appendingPathComponent("年度汇总报告.xlsx")
        XCTAssertTrue(FileManager.default.createFile(atPath: file.path, contents: Data("x".utf8)))

        let report = try LocalFolderSearch.search("报告", folders: [root])
        let hit = try XCTUnwrap(report.results.first, "本机文件夹搜索没有返回结果")
        XCTAssertTrue(hit.relativePath.hasPrefix("/"),
                      "本机 provider 改了形态（不再给绝对路径）：\(hit.relativePath)")

        let canonical = try RelativePath.canonical(hit.relativePath)
        XCTAssertFalse(canonical.hasPrefix("/"))
        XCTAssertTrue(canonical.hasSuffix("资料/年度汇总报告.xlsx"), canonical)
        XCTAssertNoThrow(try FileID.make(sourceID: "local_mac", canonicalRelativePath: canonical))
    }

    func testTheNASEmittedPathIsADeviceRootPath() throws {
        let emitted = "/允许共享/中文-1.txt"
        XCTAssertTrue(emitted.hasPrefix("/"), "核心给的是「从设备根算起」的路径")
        XCTAssertEqual(try RelativePath.canonical(emitted), "允许共享/中文-1.txt")
    }

    func testBothLeadingSlashFormsConvergeToOnePath() throws {
        let withSlash = try RelativePath.canonical("/允许共享/示例资料/a.pdf")
        let withoutSlash = try RelativePath.canonical("允许共享/示例资料/a.pdf")
        XCTAssertEqual(withSlash, "允许共享/示例资料/a.pdf")
        XCTAssertEqual(withoutSlash, withSlash,
                       "带不带前导斜杠是适配器的写法差异，不能变成两个身份")
    }

    func testFileIDNeverRepairsItsInput() throws {
        let source = try String(contentsOf: Self.clientRoot
            .appendingPathComponent("Sources/FlashFindCore/FileID.swift"), encoding: .utf8)
        XCTAssertTrue(source.contains("RelativePath.isSafe"), "没读到 FileID.swift，这条会假绿")
        XCTAssertFalse(source.contains("RelativePath.canonical"),
                       "身份层开始规范化路径了：应当由 provider 侧收敛，见 §4.6.3")
    }

    private static var clientRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }
}
