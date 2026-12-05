import XCTest
@testable import FlashFindCore

final class MCPIntegrationPromptTests: XCTestCase {

    private let installed = MCPIntegrationPrompt(
        helperPath: "/Applications/闪寻.app/Contents/Helpers/flashfind-mcp")

    private let moved = MCPIntegrationPrompt(
        helperPath: "/Users/someone/Applications/闪寻 Beta.app/Contents/Helpers/flashfind-mcp")

    func testTheHelperPathFollowsTheBundle() {
        XCTAssertEqual(
            MCPIntegrationPrompt.helperPath(forAppAt: URL(fileURLWithPath: "/Applications/闪寻.app")),
            "/Applications/闪寻.app/Contents/Helpers/flashfind-mcp")

        XCTAssertEqual(
            MCPIntegrationPrompt.helperPath(
                forAppAt: URL(fileURLWithPath: "/Users/someone/Applications/闪寻 Beta.app")),
            "/Users/someone/Applications/闪寻 Beta.app/Contents/Helpers/flashfind-mcp")
    }

    func testTheHelperPathNeverDoublesASlash() {
        for raw in ["/Applications/闪寻.app", "/Applications/闪寻.app/"] {
            let path = MCPIntegrationPrompt.helperPath(forAppAt: URL(fileURLWithPath: raw))
            XCTAssertFalse(path.contains("//"), "路径拼出了双斜杠：\(path)")
            XCTAssertEqual(path, "/Applications/闪寻.app/Contents/Helpers/flashfind-mcp",
                           "输入 \(raw) 时的路径不对")
        }
    }

    func testThePromptCarriesThePathItWasGivenAndNoOther() {
        XCTAssertTrue(moved.text.contains(moved.helperPath))
        XCTAssertFalse(moved.text.contains("/Applications/闪寻.app/Contents/Helpers"),
                       "提示词里混进了写死的安装位置——包被挪走之后这句话就是错的")
    }

    func testThePromptListsEveryWireOperation() {
        let exposed = AuthorityWire.Operation.allCases
            .filter { $0 != .ping }
            .map(\.rawValue)
        XCTAssertEqual(Set(MCPIntegrationPrompt.toolNames), Set(exposed))
        for name in MCPIntegrationPrompt.toolNames {
            XCTAssertTrue(installed.text.contains(name), "提示词里没有 \(name)")
        }
    }

    func testTheSpelledOutCountMatchesTheToolList() {
        XCTAssertEqual(MCPIntegrationPrompt.toolNames.count, 6)
        XCTAssertTrue(installed.text.contains("这六个"), "数字与工具列表脱节了")
    }

    func testThePromptPinsStdioAndEmptyArguments() {
        XCTAssertTrue(installed.text.contains("stdio"))
        XCTAssertTrue(installed.text.contains("参数：无"))
        XCTAssertTrue(installed.text.contains("flashfind"))
    }

    func testTheThreeVerificationStepsStartWithListSources() {
        for marker in ["1. 调 list_sources", "2. 调 locate", "3. 调 get_metadata"] {
            XCTAssertTrue(installed.text.contains(marker), "缺少验证步骤：\(marker)")
        }
        XCTAssertTrue(installed.text.contains("recent"), "第三步没有落到 recent")
    }

    func testTheLocateStepRejectsPathArguments() {
        XCTAssertTrue(installed.text.contains("不接受路径参数"),
                      "第 2 步没有声明 locate 不收路径参数")
        XCTAssertTrue(installed.text.contains("查找范围由勾选的来源决定"),
                      "第 2 步没有说清范围来自勾选的来源")
        XCTAssertFalse(installed.text.contains("在我提到的目录"),
                       "又出现了诱导传目录的旧文案")
    }

    func testThePromptForbidsGuessingPaths() {
        XCTAssertTrue(installed.text.contains("不要猜路径"))
    }

    func testThePromptCarriesThePrivacyPromise() {
        XCTAssertTrue(installed.text.contains("勾选"))
        XCTAssertTrue(installed.text.contains("不读文件内容"))
        XCTAssertTrue(installed.text.contains("不上传"))
    }

    func testThePromptExplainsKeywordOnlyMatchingAndSourceFailures() {
        let text = installed.text
        XCTAssertTrue(text.contains("只按文件名和路径匹配关键词"))
        XCTAssertTrue(text.contains("先用 search"), "描述性长句要先走宽口径 search")
        XCTAssertTrue(text.contains("score 为 0"), "零分不是命中")
        XCTAssertTrue(text.contains("relative_path 是相对各来源自己根目录的路径"))
        XCTAssertTrue(text.contains("warnings 里若提示某个来源不可用"))
        XCTAssertTrue(text.contains("不要改用命令行全盘扫描兜底"),
                      "Phase 11 现场：Codex 把 try a different source 读成换手段")
    }

    func testThePromptCarriesNoMachineIdentifiers() {
        for token in ["/Users/", "192.168.", "password", "密码", "token"] {
            XCTAssertFalse(installed.text.contains(token), "提示词里混进了 \(token)")
        }
    }

    func testTheOtherClientsNoteNamesNoClientSyntax() {
        let note = MCPIntegrationText.otherClientsDetail
        for forbidden in ["config.toml", "mcpServers", "claude mcp add"] {
            XCTAssertFalse(note.contains(forbidden),
                           "折叠说明里写了没验证过的客户端语法：\(forbidden)")
        }
        XCTAssertTrue(note.contains("命令"), "没说清要填的是命令")
        XCTAssertTrue(note.contains("参数"), "没说清参数留空")
    }
}
