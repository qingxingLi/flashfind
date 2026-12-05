import XCTest
@testable import FlashFindCore

final class AdapterErrorKindParityTests: XCTestCase {

    private var clientRoot: URL {
        let here = URL(fileURLWithPath: #filePath)
        return here.deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func loadContract() throws -> (userFacing: Set<String>, internal: Set<String>) {
        let url = clientRoot
            .appendingPathComponent("MyNASCore")
            .appendingPathComponent("error_kinds.json")
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw ContractError.missing(url.path)
        }
        let data = try Data(contentsOf: url)
        let obj = try JSONSerialization.jsonObject(with: data)
        guard let dict = obj as? [String: Any],
              let uf = dict["userFacing"] as? [String],
              let int = dict["internal"] as? [String] else {
            throw ContractError.malformed
        }
        return (Set(uf), Set(int))
    }

    private func scanDartKindLiterals() -> Set<String> {
        let root = clientRoot.appendingPathComponent("MyNASCore")
        var found: Set<String> = []
        let pattern = "\\b(?:AdapterFailure|CoreError)\\s*\\(\\s*'([A-Za-z][A-Za-z0-9]*)'"
        guard let re = try? NSRegularExpression(pattern: pattern, options: []) else {
            XCTFail("正则编译失败")
            return []
        }
        for dir in ["lib", "bin"] {
            let dirURL = root.appendingPathComponent(dir)
            guard let e = FileManager.default.enumerator(
                at: dirURL, includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]) else { continue }
            for case let file as URL in e where file.pathExtension == "dart" {
                guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
                let range = NSRange(text.startIndex..., in: text)
                for m in re.matches(in: text, options: [], range: range) {
                    if let r = Range(m.range(at: 1), in: text) {
                        found.insert(String(text[r]))
                    }
                }
            }
        }
        return found
    }

    func testContractFileIsReachable() {
        XCTAssertNoThrow(try loadContract(), "缺少 error_kinds.json；先跑 dart run bin/export_error_kinds.dart")
    }

    func testDartSourceScanFindsKinds() throws {
        let scanned = scanDartKindLiterals()
        XCTAssertGreaterThan(scanned.count, 20,
                             "只扫到 \(scanned.count) 个 kind——正则或路径已经失效，下面几条测试会假绿")
    }

    func testEveryDartKindIsRegisteredInSwift() throws {
        let contract = try loadContract()
        let scanned = scanDartKindLiterals()
        let dartKinds = contract.userFacing.union(contract.internal).union(scanned)
        let missing = dartKinds.subtracting(NASSearchFailureText.registeredKinds).sorted()
        XCTAssertTrue(missing.isEmpty,
                      """
                      这些 kind 核心会抛出，但 Swift 不认得，界面只能显示
                      「设备返回了未预期的错误（<kind>）」：
                      \(missing.joined(separator: "\n"))
                      在 NASSearchFailureText.sentences 补中文主句，
                      或确认它不该出现在提示里后加进 internalKinds。
                      """)
    }

    func testEveryUserFacingKindHasChineseSentence() throws {
        let contract = try loadContract()
        let noSentence = contract.userFacing.filter { kind in
            guard let s = NASSearchFailureText.sentences[kind] else { return true }
            return s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }.sorted()
        XCTAssertTrue(noSentence.isEmpty,
                      "这些 kind 在 Dart 侧被标为 userFacing，但 Swift 没有文案：\(noSentence)")
    }

    func testSentencesAreHumanReadableNotEchoes() {
        for (kind, sentence) in NASSearchFailureText.sentences {
            XCTAssertFalse(sentence == kind, "\(kind) 的文案就是 kind 本身，等于没翻译")
            XCTAssertGreaterThan(sentence.count, 4, "\(kind) 的文案过短：\(sentence)")
        }
    }

    func testUserFacingAndInternalDoNotOverlap() throws {
        let contract = try loadContract()
        let both = contract.userFacing.intersection(contract.internal).sorted()
        XCTAssertTrue(both.isEmpty, "同时出现在两类里，Swift 侧该不该给文案无法判定：\(both)")

        let swiftBoth = Set(NASSearchFailureText.sentences.keys)
            .intersection(NASSearchFailureText.internalKinds).sorted()
        XCTAssertTrue(swiftBoth.isEmpty, "Swift 侧同一个 kind 既有文案又标为 internal：\(swiftBoth)")
    }

    func testDescribeCoversAllRegisteredKinds() {
        for kind in NASSearchFailureText.sentences.keys.sorted() {
            let text = NASSearchFailureText.describe(kind: kind, apiCode: nil)
            XCTAssertFalse(text.isEmpty, "\(kind) 翻出来是空的")
            XCTAssertFalse(text.contains("未预期的错误"),
                           "\(kind) 已登记，却落进了兜底分支：\(text)")
        }
    }

    func testReportSwiftOnlyKinds() throws {
        let contract = try loadContract()
        let dartKinds = contract.userFacing.union(contract.internal).union(scanDartKindLiterals())
        let onlySwift = NASSearchFailureText.registeredKinds.subtracting(dartKinds).sorted()
        if !onlySwift.isEmpty {
            print("""
                  [AdapterErrorKindParityTests] Swift 有但 Dart 已无来源的 kind（历史遗留，不阻断）：
                  \(onlySwift.joined(separator: ", "))
                  """)
        }
    }

    private enum ContractError: Error {
        case missing(String)
        case malformed
    }
}
