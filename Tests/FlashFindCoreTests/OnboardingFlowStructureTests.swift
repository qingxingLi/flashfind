import XCTest

private func clientRoot() -> URL {
    URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
}

private func clientSource(_ relativePath: String) throws -> String {
    try String(contentsOf: clientRoot().appendingPathComponent(relativePath), encoding: .utf8)
}

final class OnboardingFlowStructureTests: XCTestCase {
    func testNetworkOnboardingWaitsForUserInsteadOfScanningAndExpanding() throws {
        let source = try clientSource("Sources/FlashFind2App/OnboardingView.swift")
        let start = try XCTUnwrap(source.range(of: "private struct NetworkStep: View"))
        let end = try XCTUnwrap(source.range(of: "private struct FinishStep: View"))
        let network = String(source[start.lowerBound..<end.lowerBound])
        XCTAssertFalse(network.contains("LocalNetworkDiscovery()"), "引导不应自行开始局域网发现")
        XCTAssertFalse(network.contains("discovery.start("), "查找设备必须由添加流程里的用户操作触发")
        XCTAssertFalse(network.contains("ForEach(discovery.devices)"), "设备列表不能随发现结果撑大引导窗口")
        XCTAssertTrue(network.contains("NASWizardWindow.shared.show(model: model)"), "保留主动添加入口")
    }

    func testShortcutOnboardingStepOnlyDisplaysTheShortcut() throws {
        let viewSource = try clientSource("Sources/FlashFind2App/OnboardingView.swift")
        let start = try XCTUnwrap(viewSource.range(of: "private struct ShortcutStep: View"))
        let end = try XCTUnwrap(viewSource.range(of: "private struct PermissionStep: View"))
        let step = String(viewSource[start.lowerBound..<end.lowerBound])

        for forbidden in ["beginShortcutRecording", "cancelShortcutRecording",
                          "resetGlobalShortcut", "isRecordingShortcut",
                          "showSearchDemo", "showFlashFind2", "noteShortcutWorked"] {
            XCTAssertFalse(step.contains(forbidden),
                           "快捷键步不许调用真实快捷键或打开任何窗口：\(forbidden)")
        }
        XCTAssertTrue(step.contains("model.globalShortcut.displayName"), "要告诉用户按哪个键")
        XCTAssertTrue(step.contains("设置"), "要说明以后能在设置里改")
        XCTAssertTrue(step.contains("onboarding-shortcut-display"))

        XCTAssertTrue(viewSource.contains("case .shortcut: return \"知道了，下一步\""),
                      "用按钮推进，而不是让用户去按快捷键")
        XCTAssertTrue(viewSource.contains("case .shortcut: return \"跳过这一步\""),
                      "这一步要能跳过")
        XCTAssertFalse(viewSource.contains("showSearchDemo"), "快捷键步不再打开演示面板")

        let windowSource = try clientSource("Sources/FlashFind2App/OnboardingWindow.swift")
        XCTAssertFalse(windowSource.contains("showSearchDemo"))
        XCTAssertFalse(windowSource.contains("pushOnboardingShortcutPressed"),
                       "引导窗口不再监听快捷键按下")
    }
}
