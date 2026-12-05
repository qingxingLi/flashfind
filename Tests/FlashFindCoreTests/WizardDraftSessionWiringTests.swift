import XCTest
@testable import FlashFindCore

final class WizardDraftSessionWiringTests: XCTestCase {


    private func controllerSource() throws -> String {
        let clientRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let url = clientRoot.appendingPathComponent("Sources/FlashFind2App/NASSourceWizardController.swift")
        return try String(contentsOf: url, encoding: .utf8)
    }

    private func body(of name: String, in source: String) throws -> String {
        guard let signature = source.range(of: "func \(name)(") ?? source.range(of: "func \(name) (") else {
            throw XCTSkip("控制器里找不到 func \(name)，名字改了就要同步改这条断言")
        }
        guard let braceStart = source[signature.upperBound...].firstIndex(of: "{") else {
            XCTFail("func \(name) 没有函数体")
            return ""
        }
        var depth = 0
        var index = braceStart
        while index < source.endIndex {
            switch source[index] {
            case "{": depth += 1
            case "}":
                depth -= 1
                if depth == 0 { return String(source[braceStart...index]) }
            default: break
            }
            index = source.index(after: index)
        }
        XCTFail("func \(name) 的花括号没有配平"); return ""
    }


    func testEditSourceBorrowsLiveSession() throws {
        let source = try controllerSource()
        let method = try body(of: "editSource", in: source)
        XCTAssertTrue(method.contains("nativeProviders[id]"),
                      "编辑入口要去看管理器里这台来源有没有活实例")
        XCTAssertTrue(method.contains("live.ready") || method.contains("?.ready"),
                      "只有 ready（已登录）的实例才能借；没连上的仍要用户先点连接")
        XCTAssertTrue(method.contains("adoptLiveSession("),
                      "借活会话必须走唯一的那条实现")
        let adopt = try body(of: "adoptLiveSession", in: source)
        XCTAssertTrue(adopt.contains(".borrowed("),
                      "活着就必须记成「借来的」——记成自己建的，取消时就会断开用户正在用的连接")
        XCTAssertTrue(adopt.contains("draftSource.scopes = live.config.scopes"),
                      "界面已选位置必须取自这个活实例本身，不能来自状态字典的旧值")
    }


    func testToggleScopeUsesSessionOwnershipNotPendingProvider() throws {
        let source = try controllerSource()
        let method = try body(of: "toggleDraftScope", in: source)
        XCTAssertTrue(method.contains("mayEditDraftScopes()"),
                      "勾选要过共用的准入门，不许各写一份")
        let gate = try body(of: "mayEditDraftScopes", in: source)
        XCTAssertTrue(gate.contains("draftSession.canEditScopes"),
                      "勾选是否可用要问会话本身（借来的也能改）")
        XCTAssertFalse(gate.contains("pendingProvider != nil"),
                       "旧的判定「有没有本次新连的会话」会让编辑已连接来源时永远提示「请先完成连接」")
        for entry in ["toggleDraftScope", "selectAllDraftScopes", "clearAllDraftScopes"] {
            let body = try body(of: entry, in: source)
            XCTAssertTrue(body.contains("mayEditDraftScopes()"),
                          "\(entry) 没过准入门：按下去可能什么都不说")
        }
    }


    func testCancelReleasesSessionThroughOwnership() throws {
        let method = try body(of: "cancelDraft", in: try controllerSource())
        XCTAssertFalse(method.contains(".disconnect()"),
                       "取消编辑不许直接断开：借来的会话是用户正在用的连接")
        XCTAssertTrue(method.contains("release(persistedScopes:"),
                      "收尾必须交给 DraftSession.release —— 它会按所有权决定断开还是回滚")
    }

    func testCommitInstallsOnlyWizardOwnedSession() throws {
        let method = try body(of: "commitDraft", in: try controllerSource())
        XCTAssertTrue(method.contains("session.disconnectsOnTeardown"),
                      "install 必须以所有权为条件")
        XCTAssertTrue(method.contains("installProvider(provider)"),
                      "自己建的会话仍然要交给管理器（R02）")
        XCTAssertFalse(method.contains("release(persistedScopes:"),
                       "提交不是取消：会话已经归管理器，这里不能再走 release（那会断开它）")
    }

    func testDisconnectDraftMarksBorrowedSourceOffline() throws {
        let method = try body(of: "disconnectDraft", in: try controllerSource())
        XCTAssertTrue(method.contains("session.isBorrowed"), "要区分借来的会话")
        XCTAssertTrue(method.contains("$0.health = .offline"), "断开后来源状态必须同步变离线")
        XCTAssertTrue(method.contains("$0.requiredAction = .retry"), "要给用户一个「重新连接」的入口")
    }
}
