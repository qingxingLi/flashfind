import XCTest
@testable import FlashFindCore

final class AppLayerStructureTests: XCTestCase {

    private var packageRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ name: String, in subdir: String) throws -> String {
        try String(contentsOf: packageRoot.appendingPathComponent("Sources/\(subdir)/\(name)"),
                   encoding: .utf8)
    }

    private func appSource(_ name: String) throws -> String {
        try source(name, in: "FlashFind2App")
    }

    private func coreSource(_ name: String) throws -> String {
        try source(name, in: "FlashFindCore")
    }

    private func codeOnly(_ source: String) -> String {
        source.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
    }

    private func appModelCode() throws -> String {
        return try AppModelSource.read(callerFilePath: #filePath)
    }

    func testAppModelScanCoversTheSplitOutPartitions() throws {
        let dir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/FlashFind2App")
        let partitions = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("AppModel+") && $0.pathExtension == "swift" }
        XCTAssertFalse(partitions.isEmpty, "没有任何 AppModel+ 分区，本条断言失去意义")

        let code = try appModelCode()
        XCTAssertTrue(code.contains("final class AppModel"), "主文件没被扫进来")
        for url in partitions {
            let head = try String(contentsOf: url, encoding: .utf8)
            guard let m = head.range(of: "func ") else { continue }
            let after = head[m.upperBound...]
            let name = after.prefix { !$0.isWhitespace && $0 != "(" }
            XCTAssertTrue(code.contains("func " + name),
                          "分区 \(url.lastPathComponent) 的实现没进扫描范围")
        }
    }

    func testSourceScanActuallyReadsFiles() throws {
        let code = try appModelCode()
        XCTAssertTrue(code.contains("final class AppModel"), "没读到 AppModel.swift，下面几条会假绿")
        XCTAssertGreaterThan(code.count, 50_000, "读到的是空壳")
    }

    func testEventMonitorLivesOnlyInShortcutController() throws {
        let appModel = try appModelCode()
        XCTAssertFalse(appModel.contains("addLocalMonitorForEvents"),
                       "AppModel 不该再装事件监视器；录制归 ShortcutController")
        XCTAssertFalse(appModel.contains("NSEvent.removeMonitor"),
                       "AppModel 不该再卸事件监视器；卸载路径只有 ShortcutController 里那两条")

        let controller = codeOnly(try appSource("ShortcutController.swift"))
        XCTAssertTrue(controller.contains("addLocalMonitorForEvents"))
        XCTAssertTrue(controller.contains("func cancelRecording()"), "缺少正常结束时的卸载路径")
        XCTAssertTrue(controller.contains("deinit"), "缺少释放时的卸载路径")
    }

    func testShortcutChangesAreBridgedToAppModel() throws {
        let appModel = try appModelCode()

        for name in ["globalShortcut", "shortcutStatus", "shortcutAvailable", "isRecordingShortcut"] {
            let publishedLine = appModel.split(separator: "\n").first { line in
                line.contains("@Published") && line.contains(name)
            }
            XCTAssertNil(publishedLine,
                         "\(name) 不该再是 AppModel 的 @Published，应转发到 ShortcutController")
        }

    }


    func testFileOpeningCallsLiveOnlyInResultActionController() throws {
        let appModel = try appModelCode()
        for call in ["activateFileViewerSelecting", "QuickLookPreview.present",
                     "NSPasteboard.general"] {
            XCTAssertFalse(appModel.contains(call),
                           "AppModel 不该再直接 \(call)；结果动作归 ResultActionController")
        }

        let controller = codeOnly(try appSource("ResultActionController.swift"))
        XCTAssertFalse(controller.contains("activateFileViewerSelecting"),
                       "controller 不该再直连访达，判定与执行都归 FileViewerRevealer")
        XCTAssertTrue(controller.contains("QuickLookPreview.present"))
        let revealer = codeOnly(try appSource("FileViewerRevealer.swift"))
        XCTAssertTrue(revealer.contains("activateFileViewerSelecting"),
                      "访达那条路要保留「打开并选中文件」的能力")
    }

    func testRevealRespectsTheUsersDefaultFileViewer() throws {
        let controller = codeOnly(try appSource("ResultActionController.swift"))
        let routing = codeOnly(try coreSource("FileViewerRouting.swift"))
        XCTAssertTrue(routing.contains("enum FileViewerRouting"), "判定不在 Core")
        XCTAssertFalse(routing.contains("NSWorkspace") || routing.contains("UserDefaults"),
                       "Core 判定层不许碰 AppKit / 偏好，否则又变成不可测")

        let revealBlock = try XCTUnwrap(braceBlock(after: "if reveal", in: controller),
                                        "ResultActionController 找不到 reveal 分支")
        XCTAssertTrue(revealBlock.contains("FileViewerRevealer.reveal(url)"),
                      "reveal 必须走共享执行器，由 Core 路由决定用访达还是第三方")
        XCTAssertFalse(revealBlock.contains("activateFileViewerSelecting"),
                       "reveal 分支直接强制访达会绕过用户的默认文件管理器")

        let download = try XCTUnwrap(braceBlock(after: "func downloadToFolder(", in: controller),
                                     "找不到「下载到…」动作")
        XCTAssertTrue(download.contains("FileViewerRevealer.reveal(dest)"),
                      "下载到…完成后的定位要与 reveal 同口径")
        XCTAssertFalse(download.contains("activateFileViewerSelecting"))

        let quickLook = codeOnly(try appSource("QuickLookPreview.swift"))
        XCTAssertTrue(quickLook.contains("FileViewerRevealer.reveal(url)"),
                      "Quick Look 失败兜底也要走同一个执行器")
        XCTAssertFalse(quickLook.contains("activateFileViewerSelecting"))

        let revealer = codeOnly(try appSource("FileViewerRevealer.swift"))
        XCTAssertTrue(revealer.contains("FileViewerRouting.route(for:"),
                      "执行器必须调用 Core 的单一判据")
        XCTAssertTrue(revealer.contains("withApplicationAt:"),
                      "第三方那条路要显式把所在目录交给用户选的 App")
    }

    func testOpeningAFolderRespectsTheUsersDefaultFileViewer() throws {
        let controller = codeOnly(try appSource("ResultActionController.swift"))
        let routing = codeOnly(try coreSource("FileViewerRouting.swift"))
        let revealer = codeOnly(try appSource("FileViewerRevealer.swift"))
        let openBody = try XCTUnwrap(braceBlock(after: "func open(", in: controller),
                                     "ResultActionController 里找不到 func open(")

        XCTAssertTrue(routing.contains("enum FileViewerOpenRoute"), "双击打开的判据不在 Core")
        XCTAssertTrue(routing.contains("func openingRoute("), "Core 缺双击打开的路由")
        XCTAssertTrue(routing.contains("preferredViewerBundleIdentifier"),
                      "reveal 与双击打开必须共用「谁是用户偏好」这唯一出处")
        XCTAssertFalse(routing.contains("NSWorkspace") || routing.contains("UserDefaults"),
                       "Core 判定层不许碰 AppKit / 偏好")

        XCTAssertEqual(openBody.components(separatedBy: "NSWorkspace.shared.open(").count - 1, 1,
                       "func open 里只允许网页兜底那一次系统打开；双击必须走共享执行器")
        XCTAssertTrue(openBody.contains("FileViewerRevealer.open(url, itemKind: row.kind)"),
                      "双击要把结果行的 kind 一并交给执行器，才能区分文件夹与普通文件")

        XCTAssertTrue(revealer.contains("FileViewerRouting.route(for:"),
                      "reveal 链必须调用 Core 的单一判据")
        XCTAssertTrue(revealer.contains("FileViewerRouting.openingRoute(for:"),
                      "双击打开链必须调用同一份 Core 判据，不许另写一份判定")
        XCTAssertTrue(revealer.contains("activates = true"),
                      "第三方文件管理器必须显式置前，否则窗口开在后面用户仍以为开的是访达")
        XCTAssertTrue(revealer.contains("error == nil"),
                      "第三方打开要用异步回调的真实结果，不许无条件 return true")
    }

    func testOpenFileHidesPanelAndDoesNotStealFocus() throws {
        let controller = codeOnly(try appSource("ResultActionController.swift"))
        let openBody = try XCTUnwrap(braceBlock(after: "func open(", in: controller),
                                     "ResultActionController 里找不到 func open(")
        let successBlock = try XCTUnwrap(
            braceBlock(after: "FileViewerRevealer.open(url, itemKind: row.kind)", in: openBody),
            "func open 里找不到双击打开的完成回调块")
        XCTAssertTrue(successBlock.contains("onHidePanel()"),
                      "打开文件成功后必须收起浮窗（onHidePanel）")
        XCTAssertFalse(openBody.contains("NSApp.activate"),
                       "打开文件后不许 NSApp.activate 抢焦点，浮窗收起后目标 App 应保持前台")
    }

    func testAutoConnectRetriesThroughRunner() throws {
        let appModel = try appModelCode()
        XCTAssertTrue(appModel.contains("NASAutoConnectRunner()"),
                      "开机自动连接应交给驱动器，而不是自己发一次就了事")
        XCTAssertTrue(appModel.contains("await runner.run()"))
        XCTAssertEqual(appModel.components(separatedBy: "connectIntent.begin").count - 1, 1,
                       "一次自动连接只能登记一次连接意图")
        XCTAssertTrue(appModel.contains("async throws -> Bool"),
                      "单次连接要回报「是否连上」，宿主据此决定要不要重试")
    }

    func testOpenFailureIsForwardedButStillBridged() throws {
        let appModel = try appModelCode()
        XCTAssertFalse(appModel.contains("struct OpenFailure"),
                       "OpenFailure 的定义应随动作一起搬到 ResultActionController")
        XCTAssertTrue(appModel.contains("var openFailure"),
                      "界面写的是 model.openFailure，转发属性必须保留")
        XCTAssertTrue(appModel.contains("set { resultActions.failure = newValue }"),
                      "openFailure 必须可写，否则界面上的「关闭」失效")
        XCTAssertTrue(appModel.contains("changeForwarder?.forward(resultActions)"),
                      "resultActions 必须接进统一的变更汇流，否则提示条不刷新")
    }

    func testNoPrivateErrorTranslationInAppModel() throws {
        let appModel = try appModelCode()
        XCTAssertFalse(appModel.contains("openErrorMessage"),
                       "打开失败的翻译已统一到 OpenFailureText（Core，可测），AppModel 不该再留私有版本")
    }

    func testOpenFailureBannerOwnsItsHeightAndLeavesWithTheQuery() throws {
        let resultsPage = codeOnly(try appSource("SearchResultsPanel.swift"))
        let content = try XCTUnwrap(braceBlock(after: "private var contentModuleHeight", in: resultsPage),
                                    "找不到 contentModuleHeight")
        XCTAssertTrue(content.contains("openFailureBannerHeight"),
                      "结果模块的高度必须算上提示条，否则提示条撑不开、被切成窄边")

        let sizing = try XCTUnwrap(braceBlock(after: "private var expandedHeight", in: resultsPage),
                                   "找不到 expandedHeight")
        XCTAssertFalse(sizing.contains("openFailureBannerHeight"),
                       "提示条高度不能在两处各加一遍，否则列表与提示条之间会多出一条空白")

        let controller = codeOnly(try appSource("SearchPanelController.swift"))
        let place = try XCTUnwrap(braceBlock(after: "private func layoutForResults(", in: controller),
                                  "找不到 layoutForResults")
        XCTAssertTrue(place.contains("gap: SearchModuleLayout.moduleGap"),
                      "两块窗口之间那道空白仍由 Core 的 moduleGap 决定（现在是窗口间距）")

        let banner = try XCTUnwrap(
            braceBlock(after: "struct OpenFailureBanner", in: codeOnly(try appSource("SearchStateView.swift"))),
            "找不到 OpenFailureBanner")
        XCTAssertTrue(banner.contains("SearchLayout.openFailureBannerHeight"),
                      "提示条高度要取自 SearchLayout（与 panelHeight 同源），不能各写一个数")
        XCTAssertTrue(banner.contains("lineLimit(2)"),
                      "固定高度下正文必须限行，否则长句被拦腰截断又没有别的读法")

        let appModel = try appModelCode()
        let changed = try XCTUnwrap(braceBlock(after: "func changedQuery", in: appModel),
                                    "找不到 changedQuery")
        XCTAssertTrue(changed.contains("openFailure = nil"),
                      "查询一变就要清掉上一条结果的打开失败提示，否则它会对着空列表报错")
    }

    func testWizardBuildsEveryProviderThroughOneFactory() throws {
        let wizard = codeOnly(try appSource("NASSourceWizardController.swift"))
        let factory = try XCTUnwrap(braceBlock(after: "private func makeProvider", in: wizard),
                                    "找不到 makeProvider")
        XCTAssertTrue(factory.contains("provider.mountService = mountService"),
                      "挂载服务要在工厂里装：漏了就是「能搜、不能开」")
        XCTAssertEqual(wizard.components(separatedBy: "NASSearchProvider(bridge:").count - 1, 1,
                       "Provider 的构造只许出现在 makeProvider 里，别处手写必然漏装依赖")
        XCTAssertEqual(wizard.components(separatedBy: "makeProvider(sharedBridge").count - 1, 2,
                       "连接与「确认证书后继续」两条路都必须走工厂")
    }


    func testLocalSourceChangesAreBridgedToAppModel() throws {
        let appModel = try appModelCode()

        for name in ["localEnabled", "localFolders", "localSearchMode", "localSearchAvailabilityMessage",
                     "mountedSMBShares", "importedSMBShare", "mountedSMBDiscoveryCompleted",
                     "mountedSMBDiscoveryError"] {
            let publishedLine = appModel.split(separator: "\n").first { line in
                line.contains("@Published") && line.contains(name)
            }
            XCTAssertNil(publishedLine,
                         "\(name) 不该再是 AppModel 的 @Published，应转发到 LocalSourceController")
        }

    }

    func testLocalSourceMechanicsLiveOnlyInController() throws {
        let appModel = try appModelCode()
        XCTAssertFalse(appModel.contains("volumeIsLocalKey"),
                       "选择本机文件夹（含排除网络卷）应归 LocalSourceController")
        XCTAssertFalse(appModel.contains("ff2.localSearchMode"),
                       "本机搜索方式的偏好读写应归 LocalSourceController")

        let controller = codeOnly(try appSource("LocalSourceController.swift"))
        XCTAssertTrue(controller.contains("volumeIsLocalKey"))
        XCTAssertTrue(controller.contains("ff2.localSearchMode"))
    }


    func testWizardChangesAreBridgedToAppModel() throws {
        let appModel = try appModelCode()

        for name in ["draftSource", "draftStatus", "draftBusy", "draftConnected", "draftAvailableShares",
                     "nasSources", "nasSourceStatus", "nativeProviders", "selectedSourceID",
                     "nativeNASPassword", "nativeNASOTP", "nasTrustCandidate"] {
            let publishedLine = appModel.split(separator: "\n").first { line in
                guard line.contains("@Published") else { return false }
                return line.contains(name + " ") || line.contains(name + ":")
            }
            XCTAssertNil(publishedLine,
                         "\(name) 不该再是 AppModel 的 @Published，应转发到 NASSourceWizardController")
        }

    }

    func testWizardMechanicsLiveOnlyInController() throws {
        let appModel = try appModelCode()
        for marker in ["ConnectionAttemptGate", "PlainHTTPRetryOffer",
                       "SecureStorage.delete", "scopeSelectionSequence"] {
            XCTAssertFalse(appModel.contains(marker),
                           "\(marker) 应只出现在 NASSourceWizardController 里")
        }

        let controller = codeOnly(try appSource("NASSourceWizardController.swift"))
        for marker in ["ConnectionAttemptGate", "PlainHTTPRetryOffer",
                       "SecureStorage.delete", "scopeSelectionSequence"] {
            XCTAssertTrue(controller.contains(marker))
        }
    }

    func testWizardPreferencesIsInjectedAtConstruction() throws {
        let appModel = try appModelCode()
        XCTAssertTrue(appModel.contains("NASSourceWizardController(preferences:"),
                      "构造 wizard 时必须把 preferences 传进去")
        let controller = codeOnly(try appSource("NASSourceWizardController.swift"))
        XCTAssertTrue(controller.contains("init(preferences:"))
        XCTAssertFalse(controller.contains("var preferences"),
                       "可选闭包漏装配也能编译过；必须用构造注入让编译器强制")
    }

    func testSourcesStorageKeyHasSingleDefinition() throws {
        let appModel = try appModelCode()
        XCTAssertFalse(appModel.contains("ff2.nasSources.v1"),
                       "落盘 key 应只在 NASSourceWizardController.sourcesStorageKey 里写一次")
    }

    func testNoLocalSearchWordingInAppModel() throws {
        let appModel = try appModelCode()
        for phrase in ["不会自动扫描全盘", "仅搜索已明确选择的", "UI 样例：系统 Spotlight 已关闭"] {
            XCTAssertFalse(appModel.contains(phrase),
                           "本机搜索文案应只在 Core 的 LocalSearchText 里写一次：\(phrase)")
        }
    }


    func testMasterSwitchInitialValueComesFromCore() throws {
        let appModel = try appModelCode()
        XCTAssertTrue(appModel.contains("NASMasterSwitch.resolve("),
                      "总开关初始值应由 Core 的 NASMasterSwitch 判定（空偏好必须默认开启）")
        XCTAssertFalse(appModel.contains("?? defaults.bool(forKey:"),
                      "对不存在的 key 用 bool(forKey:) 会得到 false，把新装用户的总开关关掉")
    }

    func testMasterSwitchIsOnlySurfacedWhenOffAndIsTwoWayBound() throws {
        let settings = codeOnly(try appSource("SettingsView.swift"))
        XCTAssertFalse(settings.contains("isOn: .constant(model.enabled)"),
                       "总开关不许用 constant 绑定，点了不改模型")
        XCTAssertTrue(settings.contains("model.enabled = true; model.toggleNetwork()"),
                      "异常状态下的「打开 NAS 搜索」必须真写回模型并落盘")
        XCTAssertTrue(settings.contains("if !model.enabled && !model.nasSources.isEmpty"),
                      "总开关入口必须只在关着且有来源时才出现——正常状态不出现操作")
    }

    func testReconnectStaysReachableWithoutLifecycleButtonsOnTheListRow() throws {
        let settings = codeOnly(try appSource("SettingsView.swift"))
        XCTAssertTrue(settings.contains("model.runSourceAction(source.id, action)"),
                      "行上的按钮必须走 Core 判定出的动作分派")
        XCTAssertTrue(settings.contains("if let action = row.action"),
                      "正常行不许出现按钮：只有 action 非空时才画")
        XCTAssertTrue(settings.contains("Button(\"重新登录…\") { model.reconnectSource(source.id) }"),
                      "账号密码品牌的详情页必须保留重连入口，且走 reconnectSource 统一判定")
        XCTAssertTrue(settings.contains("Button(\"重新授权…\") { model.reconnectSource(source.id) }"),
                      "浏览器授权品牌的详情页同样要保留重连入口")
        XCTAssertTrue(settings.contains("if source.vendor.requiresAccountPassword"),
                      "「账号」这张卡必须按登录方式分叉：飞牛没有账号可展示")
        for removed in ["Button(\"断开\")", "Button(\"重新连接\")", "FFSecondaryButton(\"管理…\")", "Button(\"刷新状态\")"] {
            XCTAssertFalse(settings.contains(removed),
                           "来源行上的生命周期按钮 \(removed) 已按 UI 简化撤下")
        }
    }

    func testAuthorizationPromptHidesAndRestoresFlashFindWindows() throws {
        let source = codeOnly(try appSource("AppModel+Sources.swift"))
        XCTAssertTrue(source.contains("hideWindowsBehindAuthorizationAlert(except: alertWindow)"),
                      "授权弹窗前必须收起闪寻自己的窗口")
        XCTAssertTrue(source.contains("for window in NSApp.orderedWindows where window !== alertWindow"),
                      "不许把授权弹窗自己也收起来")
        XCTAssertTrue(source.contains("window.level.rawValue <= NSWindow.Level.floating.rawValue"),
                      "只收闪寻自己的窗口：floating 以上是系统窗口（菜单、状态栏面板），不许碰")
        XCTAssertTrue(source.contains("window.orderOut(nil)"),
                      "收起用 orderOut：close 会触发窗口关闭策略，把设置窗真的关掉")
        XCTAssertTrue(source.contains("for window in hiddenBehindAlert.reversed() { window.orderFront(nil) }"),
                      "弹窗结束后必须把窗口放回去，倒序才能保住原来谁在上面")
    }

    func testWizardCollectsAuthorizeCodeInlineInsteadOfInAPrompt() throws {
        let view = codeOnly(try appSource("NASSourceWizardView.swift"))
        XCTAssertTrue(view.contains("AuthorizeCodeField.isInline(for: model.draftSource.vendor)"),
                      "要不要摆授权码那一行必须问 Core，不许在视图里写 `vendor == .fnos`")
        XCTAssertTrue(view.contains("$model.draftAuthorizeCode"),
                      "输入框必须绑到草稿字段，否则用户粘的码传不进连接流程")
        XCTAssertTrue(view.contains("accessibilityIdentifier(\"nas-authorize-code\")"),
                      "授权码框要有固定标识（抓界面问题靠它定位）")
        XCTAssertTrue(view.contains("model.requestDraftAuthorizeCode()"),
                      "必须有「获取授权码」这个入口，否则用户不知道去哪拿码")

        let controller = codeOnly(try appSource("NASSourceWizardController.swift"))
        XCTAssertFalse(controller.contains("authorizeCodePrompter"),
                       "向导不许再借授权弹窗（用户明确要求不要弹窗）")
        XCTAssertTrue(controller.contains("authorizeCode: AuthorizeCodeField.optional(draftAuthorizeCode)"),
                      "表单里那串码必须洗完交给核心（空串要落成 nil）")
        XCTAssertTrue(controller.contains("NSWorkspace.shared.open(url)"),
                      "撞上授权态必须直接把浏览器打开，而不是等用户再点一次")
        XCTAssertTrue(controller.contains("ConnectionFailureText.authorizeInlinePrompt"),
                      "状态行必须指回表单里那一格，文案住 Core")
        XCTAssertTrue(controller.contains("guard outcome == .connected else"),
                      "「等授权码」不是失败：不许走失败收尾去覆盖状态行")
    }

    func testOTPPromptActivatesAppBeforeRunModal() throws {
        let appModel = try appModelCode()
        let region = appModel.range(of: "func promptForOTP(sourceName: String,")
        XCTAssertNotNil(region, "promptForOTP 必须存在")
        let tail = String(appModel[region!.lowerBound...])
        let end = tail.range(of: "\n    func ")?.lowerBound ?? tail.endIndex
        let body = String(tail[tail.startIndex..<end])
        XCTAssertTrue(body.contains("NSApp.activate(ignoringOtherApps: true)"),
                      "弹 OTP 框前必须激活应用，否则辅助型应用下窗口不前置")
        guard let activate = body.range(of: "NSApp.activate(ignoringOtherApps: true)"),
              let modal = body.range(of: "alert.runModal()") else {
            XCTFail("promptForOTP 必须同时有 activate 与 runModal")
            return
        }
        XCTAssertTrue(activate.lowerBound < modal.lowerBound,
                      "激活要写在 runModal 之前")
    }

    func testTheWizardFormHasNoInlineOTPField() throws {
        let view = try appSource("NASSourceWizardView.swift")
        let code = codeOnly(view)
        XCTAssertFalse(code.contains("nas-otp"), "表单里不该再有动态码输入框")
        XCTAssertFalse(code.contains("nativeNASOTP"), "表单不该再绑定动态码字段")
        XCTAssertFalse(code.contains("DisclosureGroup"), "动态码不再用折叠区承载")
    }

    func testOpenReconnectWizardShowsWizardWindow() throws {
        let appModel = try appModelCode()
        let region = appModel.range(of: "func openReconnectWizard(_ id: String, reason: String)")
        XCTAssertNotNil(region, "openReconnectWizard 必须存在")
        let tail = String(appModel[region!.lowerBound...])
        let end = tail.range(of: "\n    func ")?.lowerBound ?? tail.endIndex
        let body = String(tail[tail.startIndex..<end])
        XCTAssertTrue(body.contains("NASWizardWindow.shared.show(model: self)"),
                      "重连向导必须真的显示窗口，只改草稿状态用户看不到任何反馈")
        XCTAssertTrue(body.contains("NSApp.activate(ignoringOtherApps: true)"),
                      "显示向导前同样要先激活应用")
    }

    func testUserInitiatedReconnectAsksForOTPWithinTheSameAttempt() throws {
        let appModel = try appModelCode()
        let region = try XCTUnwrap(appModel.range(
            of: "func performConnectQuietly(config: NASSourceConfig, credential: PendingCredential,"),
            "performConnectQuietly 必须存在")
        let tail = String(appModel[region.lowerBound...])
        let end = tail.range(of: "\n    private func retryWithOTPUntilAnswered")?.lowerBound ?? tail.endIndex
        let body = String(tail[tail.startIndex..<end])

        XCTAssertTrue(body.contains("interactiveOTP: Bool = false"),
                      "必须能区分「用户点的登录」与「开机自动连」")
        XCTAssertTrue(body.contains("if interactiveOTP, let otp {"),
                      "用户点的登录遇到 OTP 必须当场提问，而不是留到下一次点击")
        XCTAssertTrue(body.contains("retryWithOTPUntilAnswered("),
                      "给码这条路必须进「问码 → 再连」的循环")

        let auto = try XCTUnwrap(appModel.range(of: "func autoConnectSavedSources()"))
        let autoBody = String(appModel[auto.lowerBound...])
        let autoEnd = autoBody.range(of: "\n    func performConnectQuietly")?.lowerBound ?? autoBody.endIndex
        XCTAssertFalse(String(autoBody[autoBody.startIndex..<autoEnd]).contains("interactiveOTP: true"),
                       "开机自动连接不能弹 OTP 框")
    }

    func testMenuBarIconIsBrandTemplateAndAppIsAccessoryOnly() throws {
        let app = codeOnly(try appSource("FlashFind2App.swift"))
        XCTAssertTrue(app.contains("Image(nsImage: StatusIcon.menuBar)"),
                      "状态栏标签必须用品牌模板图标，不许退回系统放大镜做主路径")
        XCTAssertTrue(app.contains("isTemplate = true"),
                      "必须标记模板图，跟随系统明暗配色（浅色黑、深色白）")
        XCTAssertTrue(app.contains("magnifyingglass"),
                      "素材缺失时要退回系统符号，状态栏不能空着")

        let pkgRoot = URL(fileURLWithPath: (#filePath as NSString).deletingLastPathComponent)
            .deletingLastPathComponent().deletingLastPathComponent()
        let brand = pkgRoot.appendingPathComponent("Resources/Brand")
        for name in ["ShanXunMenuIcon.png", "ShanXunMenuIcon@2x.png"] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: brand.appendingPathComponent(name).path),
                          "缺少状态栏模板图标素材 \(name)")
        }

        let data = try Data(contentsOf: pkgRoot.appendingPathComponent("Resources/Packaging/Info.plist"))
        let raw = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        let plist = try XCTUnwrap(raw as? [String: Any], "Info.plist 解析失败：顶层不是字典")
        let lsUIElement = try XCTUnwrap(plist["LSUIElement"] as? Bool, "LSUIElement 必须是布尔值")
        XCTAssertTrue(lsUIElement, "必须 LSUIElement == true：应用不进程序坞，只后台挂状态栏")
    }

    func testSearchFieldShowsBrandGlyphNotSystemMagnifier() throws {
        let field = codeOnly(try appSource("SearchFieldModule.swift"))
        XCTAssertFalse(field.contains("Image(systemName: \"magnifyingglass\")"),
                       "搜索框前导图标不许再用系统放大镜，要用自家图标")

        let row = try body(of: "row", in: field)
        guard !row.isEmpty else {
            return XCTFail("搜索框模块必须有输入行：`private var row: some View`")
        }
        XCTAssertTrue(row.contains("StatusIcon.searchFieldGlyph()"),
                      "前导图标必须取品牌字形：\(row)")
        XCTAssertTrue(row.contains("foregroundStyle(.secondary)"),
                      "品牌字形要压到系统搜索框同档灰度，不许用原色黑")
        XCTAssertTrue(row.contains("Button(action: openSettings)"),
                      "闪寻图标必须是个真按钮，接注入的 openSettings：\(row)")
        XCTAssertTrue(row.contains(".help(") && row.contains(".accessibilityLabel("),
                      "图标按钮要同时有悬停名字与读屏名字")
        XCTAssertFalse(row.contains("accessibilityHidden(true)"),
                       "它现在是入口，不许再对读屏隐藏")

        let app = codeOnly(try appSource("FlashFind2App.swift"))
        XCTAssertTrue(app.contains("BrandGlyphMetrics.fittedSize"),
                      "缩放必须走 Core 的 BrandGlyphMetrics，不许在 App 层手写尺寸")
        XCTAssertTrue(app.contains("glyph(named: \"ShanXunGlyph\""),
                      "搜索框必须取 22pt 专用那一套素材")
        XCTAssertTrue(app.contains("BrandGlyphMetrics.searchFieldHeight"),
                      "搜索框高度必须由 Core 的常量给出")
        XCTAssertTrue(app.contains("glyph(named: \"ShanXunMenuIcon\""),
                      "状态栏必须仍取状态栏那一套素材")
        XCTAssertTrue(app.contains("BrandGlyphMetrics.menuBarHeight"),
                      "状态栏高度必须由 Core 的常量给出")
        XCTAssertTrue(app.contains("private static func glyph(named name: String, height: CGFloat) -> NSImage"),
                      "两处必须共用同一条换算路径，不许各自写一份")
        XCTAssertTrue(app.contains("systemSymbolName: \"magnifyingglass\""),
                      "素材缺失时要有系统符号兜底，图标位不能空着")
    }

    func testSearchGlyphAssetsExistAndArePackaged() throws {
        let pkgRoot = URL(fileURLWithPath: (#filePath as NSString).deletingLastPathComponent)
            .deletingLastPathComponent().deletingLastPathComponent()
        let brand = pkgRoot.appendingPathComponent("Resources/Brand")
        let pngSignature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        for name in ["ShanXunGlyph.png", "ShanXunGlyph@2x.png"] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: brand.appendingPathComponent(name).path),
                          "缺少 22pt 专用素材 \(name)：跑了 tools/make-menubar-icon.swift 才有")
            let data = try Data(contentsOf: brand.appendingPathComponent(name))
            XCTAssertGreaterThan(data.count, pngSignature.count,
                                "22pt 专用素材 \(name) 是空文件")
            XCTAssertEqual(Array(data.prefix(pngSignature.count)), pngSignature,
                           "22pt 专用素材 \(name) 不是真 PNG：文件头魔数不对")
        }

        let script = try String(contentsOf: pkgRoot.appendingPathComponent("scripts/build_trial.py"),
                                encoding: .utf8)
        let declaration = script.split(separator: "\n").first { $0.contains("SEARCH_GLYPH_NAMES") }
        XCTAssertNotNil(declaration, "打包脚本必须有 22pt 素材的单一名单")
        for name in ["ShanXunGlyph.png", "ShanXunGlyph@2x.png"] {
            XCTAssertTrue(declaration?.contains("'\(name)'") == true,
                          "名单里漏了 \(name)")
        }
        let uses = script.split(separator: "\n").filter { $0.contains("SEARCH_GLYPH_NAMES") }
        XCTAssertGreaterThanOrEqual(uses.count, 3,
                                    "名单必须同时用于声明、inputs 追踪与进包拷贝，现在只有 \(uses.count) 处")
    }

    func testSearchFieldResearchButtonIsWiredForReal() throws {
        let field = codeOnly(try appSource("SearchFieldModule.swift"))
        let row = try body(of: "row", in: field)
        guard !row.isEmpty else {
            return XCTFail("搜索框模块必须有输入行：`private var row: some View`")
        }
        XCTAssertTrue(row.contains("Button(action: research)"),
                      "重新搜索必须是个真按钮，且动作接到注入的 research：\(row)")
        XCTAssertTrue(row.contains("Image(systemName: \"arrow.clockwise\")"),
                      "重新搜索要用可识别的重试图标（arrow.clockwise）")
        XCTAssertTrue(row.contains(".help(\"重新搜索\")"),
                      "按钮名字要能悬停看到（图标按钮没有文字）")
        XCTAssertTrue(row.contains(".accessibilityLabel(\"重新搜索\")"),
                      "按钮名字要能被读屏拿到")

        XCTAssertTrue(field.contains("let research: () -> Void"),
                      "research 必须是注入的闭包属性")

        let view = codeOnly(try appSource("SearchView.swift"))
        XCTAssertTrue(view.contains("research: { model.changedQuery(remote: true) }"),
                      "★ SearchView 必须把 research 接到 model.changedQuery(remote: true)："
                      + "「重新搜索」是明确意图，要连远端一起重跑（打字阶段只搜本机）")
    }

    func testTypeStepShowsBrandAndNearbyEntriesFromTheModel() throws {
        let wizard = codeOnly(try appSource("NASSourceWizardView.swift"))
        XCTAssertTrue(wizard.contains("model.selectableVendors"),
                      "可选类型必须来自模型（Core 的 ExperimentalSources），不能写死在视图里")
        XCTAssertTrue(wizard.contains("private var typeEntrySection"),
                      "第 1 步要有一块专门放这三个入口")
        XCTAssertTrue(wizard.contains("private var entryVendors"),
                      "入口列表要能补上当前品牌")
        XCTAssertTrue(wizard.contains("list + [model.draftSource.vendor]"),
                      "补的必须是**当前**这一个品牌，不是别的")
        XCTAssertTrue(wizard.contains("private var nearbyEntry"),
                      "「附近的设备」要和品牌块并排成一个入口")
        XCTAssertTrue(wizard.contains("\"nearby-open\""),
                      "附近的设备入口要有标识，界面自动化要点它")
        XCTAssertTrue(wizard.contains("if !model.draftConnected, !isEditing"),
                      "入口只在还没连上、也不是编辑已有来源时出现")
        XCTAssertFalse(wizard.contains("Vendor.allCases"),
                       "选类型不该再直接铺全部品牌")
        XCTAssertFalse(wizard.contains("supportBadge"),
                       "选项上不该再挂「已验证 / 已接入 · 未验证」这类状态标签")
    }

    func testSearchFieldPlaceholderIsTheBrandName() throws {
        let field = codeOnly(try appSource("SearchFieldModule.swift"))
        XCTAssertTrue(field.contains("TextField(\"闪寻\""),
                      "占位文案应为品牌名「闪寻」，不是功能描述")
        XCTAssertFalse(field.contains("TextField(\"搜索文件与文件夹\""),
                       "占位文案已改品牌名，别又改回全称")
        XCTAssertTrue(field.contains("accessibilityLabel(\"搜索文件与文件夹\")"),
                      "读屏标签要保留功能描述：光念「闪寻」说不出这个框干什么")
    }

    func testVendorIconsGoThroughTheSharedMarkView() throws {
        for file in ["NASSourceWizardView.swift", "SettingsView.swift"] {
            let text = codeOnly(try appSource(file))
            XCTAssertFalse(text.contains("vendor.symbol"),
                           "\(file) 不该再自己拼 vendor.symbol —— 品牌图标走 VendorIcon")
            XCTAssertTrue(text.contains("VendorIcon("),
                          "\(file) 应通过 VendorIcon 画品牌图标")
        }
        let mark = codeOnly(try appSource("VendorMarkView.swift"))
        XCTAssertTrue(mark.contains("VendorMark.designSize"),
                      "缩放基准只能取自 Core，否则各处的标记会各缩各的")
        XCTAssertTrue(mark.contains("tracedPath("),
                      "三家轮廓必须走 `tracedPath`（从用户给的原始截图描出来的闭合多边形）："
                      + "手绘过三版都不成立 —— 字母糊成一团、牛角像鹿角、环的缺口方向放反")
        XCTAssertTrue(mark.contains("closeSubpath"),
                      "描摹出来的轮廓必须闭合，否则 fill 会把缺口补上或漏填")
        XCTAssertTrue(mark.contains("eoFill"),
                      "群晖的「DSM」是负形（镂空），必须用 even-odd 填充")
        XCTAssertTrue(mark.contains("colorScheme"),
                      "标记要按深浅色选黑/白：浅色黑图形、深色白图形，不铺白底")
        XCTAssertTrue(mark.contains(".color(ink)"),
                      "填充色只能来自 `ink`（黑/白二选一），不许换成跟随 foregroundStyle")
        XCTAssertFalse(mark.contains("with: .foreground"),
                      "不许跟随 foregroundStyle —— 被外层染成强调色，三家又变同一套图标")
        XCTAssertFalse(mark.contains("accentColor"),
                      "品牌图标不许染强调色：一旦变蓝，三家又变成同一套图标")
        XCTAssertFalse(mark.contains("background(Color.white)"),
                      "不许再垫白色底块 —— 深色模式下是块白贴纸")
    }

    func testResultContextMenuHasASingleDefinition() throws {
        for file in ["SearchResultsModule.swift", "PinnedResultsWindow.swift"] {
            let text = codeOnly(try appSource(file))
            XCTAssertTrue(text.contains("ResultContextMenu("),
                          "\(file) 应通过共享的 ResultContextMenu 出菜单")
            for title in ["下载后打开", "下载到…", "在 Finder 中显示", "复制网页链接"] {
                XCTAssertFalse(text.contains("\"\(title)\""),
                               "\(file) 里不该再手写「\(title)」—— 菜单项只有 ResultContextMenu 一处")
            }
        }
        let menu = codeOnly(try appSource("ResultContextMenu.swift"))
        XCTAssertTrue(menu.contains("ResultMenuPlan.items(for: result)"),
                      "菜单内容必须来自 Core 的判定，别在视图里重新决定")
        XCTAssertFalse(menu.contains("supportsDirectDownload"),
                       "下载项不许再按品牌出现（那正是三种菜单的来源）")
        XCTAssertFalse(menu.contains("vendor"),
                       "菜单不许看品牌：三家的菜单必须一字不差")
    }

    func testWizardIsThreePagesAndCountComesFromCore() throws {
        let wizard = codeOnly(try appSource("NASSourceWizardView.swift"))

        XCTAssertTrue(wizard.contains("SourceWizardFlow.subtitle(for: page)"),
                      "「第 N 步，共 M 步」必须由 Core 出，视图不许自己拼")
        for stale in ["共 4 步", "共4步", "共四步"] {
            XCTAssertFalse(wizard.contains(stale),
                           "视图里又出现了写死的步数：\(stale)")
        }
        XCTAssertTrue(wizard.contains("SourceWizardFlow.enteringPage"),
                      "打开时落在哪一页要问 Core（新建 / 编辑 / 已连接三种）")

        for name in ["sourcePage", "connectionPage", "scopePage"] {
            XCTAssertTrue(wizard.contains("var \(name)"),
                          "缺了 \(name)：向导又回到「一屏堆完」了")
        }

        let sourcePage = try XCTUnwrap(braceBlock(after: "var sourcePage", in: wizard),
                                       "取不到 sourcePage 的块，本条断言失去意义")
        XCTAssertTrue(sourcePage.contains("typeEntrySection"),
                      "第 1 步要列出来源")
        XCTAssertFalse(sourcePage.contains("connectionSection"),
                       "第 1 步不许再把连接信息挂在下面——那正是「四步」的来源")

        let vendorEntry = try XCTUnwrap(braceBlock(after: "func vendorEntry", in: wizard),
                                        "取不到 vendorEntry 的块")
        XCTAssertTrue(vendorEntry.contains("go(to: .connection)"),
                      "选中来源后必须翻到连接信息那一页")

        XCTAssertTrue(wizard.contains(".onChange(of: model.draftConnected)"),
                      "连接成功要自动翻页")
    }

    func testConnectionSectionShowsNoExplanatoryFooter() throws {
        let wizard = codeOnly(try appSource("NASSourceWizardView.swift"))
        XCTAssertFalse(wizard.contains("connectionFooter"),
                       "连接信息不再有页脚说明")
        XCTAssertFalse(wizard.contains("群晖常见端口是 5001"),
                       "视图里不该写死群晖端口")
        XCTAssertFalse(wizard.contains("serviceHint"),
                       "品牌说明不再占页面位置")
    }

    func testSettingsPanesCarryNoExplanatoryFooters() throws {
        let settings = codeOnly(try appSource("SettingsView.swift"))
        for phrase in [
            "再次按下快捷键可隐藏搜索窗口",
            "搜索桌面、文档这类受保护的位置需要「完全磁盘访问」",
            "关掉后 AI 立刻失去连接",
            "AI 只能看到你在这里勾选的来源",
            "这一行说的是闪寻这一侧在不在等待连接",
            "历史只记在本机",
            "诊断会刷新所有来源的状态",
            "打开后，「添加搜索来源」里会一并出现",
            "从 GitHub 的发布页读取最新版本号后比对",
        ] {
            XCTAssertFalse(settings.contains(phrase),
                           "设置页又出现了说明性备注：\(phrase)")
        }

        for pane in ["private var generalForm: some View",
                     "private var advancedForm: some View"] {
            let body = braceBlock(after: pane, in: settings) ?? ""
            XCTAssertFalse(body.contains("sectionFooter"),
                           "\(pane) 里不该再有页脚说明")
        }
    }

    func testWizardCarriesNoExplanatoryHintsButKeepsFailureText() throws {
        let wizard = codeOnly(try appSource("NASSourceWizardView.swift"))
        for phrase in [
            "填 DSM 的地址与端口",
            "群晖常见端口是 5001",
            "在浏览器打开 NAS 管理页面",
            "密码存到本机凭据文件",
            "还没连上或还没选搜索位置",
            "搜索结果里会标成",
        ] {
            XCTAssertFalse(wizard.contains(phrase),
                           "向导里又出现了说明性备注：\(phrase)")
        }

        XCTAssertTrue(wizard.contains("statusSection"),
                      "连接结果那一块被删了就没任何反馈")
        XCTAssertTrue(wizard.contains("model.draftStatus"),
                      "状态文案仍要显示出来")

        XCTAssertTrue(wizard.contains("SourceConnectionLabels.forVendor(model.draftSource.vendor)"),
                      "字段标签必须跟着来源走，不能在视图里写死一套")
        XCTAssertTrue(wizard.contains("labels.addressLabel"),
                      "地址栏的标签要取自 Core 那一份")
        XCTAssertTrue(try coreSource("SourceWizardFlow.swift").contains("\"IP/域名\""),
                      "群晖那一套标签仍应是「IP/域名」")
        XCTAssertTrue(wizard.contains("\"记住密码\""), "勾选框应为「记住密码」")
    }

    func testEmptyStateDoesNotSayNASOnly() throws {
        let view = codeOnly(try appSource("SearchResultsModule.swift"))
        XCTAssertFalse(view.contains("确认 NAS 的搜索位置"),
                       "空状态提示不该把搜索位置说成只有 NAS 才需要确认")
        XCTAssertTrue(view.contains("SearchEmptyHint.title("),
                      "标题必须来自 Core，不许在视图里再拼一遍")
        XCTAssertTrue(view.contains("SearchEmptyHint.detail("),
                      "正文必须来自 Core —— 它要跟着「当前位置」变")
    }

    func testProtocolChoiceIsASegmentedPickerNotAReversedToggle() throws {
        let wizard = codeOnly(try appSource("NASSourceWizardView.swift"))

        XCTAssertTrue(wizard.contains("protocolChoiceBinding"),
                      "协议选择要用绑定，不能直接把布尔值塞进开关")
        XCTAssertTrue(wizard.contains("Picker(\"协议\""),
                      "协议要用两段并列的选择器")
        XCTAssertTrue(wizard.contains(".pickerStyle(.segmented)"),
                      "两个协议要并排显示，不是竖排单选")
        XCTAssertTrue(wizard.contains("NASProtocolChoice.allCases"),
                      "选项必须来自 Core 的枚举，不能在视图里写死两个标题")

        XCTAssertFalse(wizard.contains("Toggle(isOn: Binding(get: { model.draftUsesPlainHTTP"),
                       "协议选择不许再做成 Toggle：那个开关的方向与文案相反")
        XCTAssertFalse(wizard.contains("使用加密连接 HTTPS"),
                       "旧的反向标签不许回来")
        XCTAssertFalse(wizard.contains("使用明文 HTTP（不加密）"),
                       "旧的反向标签不许回来")
        XCTAssertFalse(wizard.contains("nas-plain-http"),
                       "旧控件的 accessibilityIdentifier 要一起换掉，别留下指向旧语义的入口")
    }

    func testProtocolBindingMapsProtocolToPlainHTTPWithoutFlipping() throws {
        let wizard = codeOnly(try appSource("NASSourceWizardView.swift"))
        XCTAssertTrue(wizard.contains("NASProtocolChoice(usesPlainHTTP: model.draftUsesPlainHTTP)"),
                      "读取方向：是否明文 → 协议")
        XCTAssertTrue(wizard.contains("model.setDraftPlainHTTP($0.usesPlainHTTP)"),
                      "写入方向：协议 → 是否明文")
        XCTAssertFalse(wizard.contains("model.setDraftPlainHTTP(!$0.usesPlainHTTP)"),
                       "写入方向不许再取反：取反就是「选加密变明文」")
    }

    func testReconnectAsksForPasswordOnlyWhenThereIsNoStoredOne() throws {
        let appModel = try appModelCode()
        XCTAssertTrue(appModel.contains("ReconnectEntryState.route(rememberPassword:"),
                      "路由必须看「配置里勾了记住」与「本机真有密码」两件事")
        XCTAssertTrue(appModel.contains("reconnectUsingStoredCredential(id, otp: nil, interactiveOTP: true)"),
                      "有已保存密码时不该再问密码，直接用它连")

        let wizard = codeOnly(try appSource("NASSourceWizardController.swift"))
        XCTAssertFalse(wizard.contains("请输入密码以重新连接"),
                       "不许再写死「请输入密码」：那句话在「本机有密码」时是错的")
        XCTAssertTrue(wizard.contains("func openReconnectWizard(_ id: String, reason: String)"),
                      "向导应当接收由判定得出的原因，而不是自己编一句")
    }

    func testCredentialSaveFailureIsNotSwallowedInWizard() throws {
        let wizard = codeOnly(try appSource("NASSourceWizardController.swift"))
        XCTAssertFalse(wizard.contains("try? await Task.detached"),
                       "保存凭据失败必须说出来，不能 try? 吞掉")
        XCTAssertTrue(wizard.contains("credentialSaveFailed"),
                      "保存失败要走一条能给用户看的路径")
    }

    func testCredentialMutationsAreAudited() throws {
        let appModel = try appModelCode()
        XCTAssertTrue(appModel.contains("CredentialStore.onMutation"),
                      "App 层必须接上凭据变更审计，否则下次再被清空仍然查不出是谁")
        XCTAssertTrue(appModel.contains("\"credentialMutation\""),
                      "审计行要有自己的事件名，便于在诊断文件里筛")
        XCTAssertFalse(appModel.contains("\"password\": mutation"),
                       "审计行里不许放密码字段")

        let wizard = codeOnly(try appSource("NASSourceWizardController.swift"))
        let entryPoints = ["SecureStorage.delete(account:",
                           "CredentialStore.applyRememberPassword(",
                           "CredentialStore.removeSource("]
        let deletions = wizard.split(separator: "\n").filter { line in
            entryPoints.contains { line.contains($0) }
        }
        XCTAssertEqual(deletions.count, 3, "删除入口就是三处，实际：\(deletions.count)")
        for line in deletions where line.contains("SecureStorage.delete(account:") {
            XCTAssertTrue(line.contains("reason:"),
                          "每一处删除都必须带上原因，否则审计分不清是谁动的：\(line)")
        }
    }


    func testSettingsUsesGlassCardsInsteadOfGroupedForm() throws {
        let settings = codeOnly(try appSource("SettingsView.swift"))
        XCTAssertTrue(settings.contains("SettingsCard("),
                      "设置页的分组要用 SettingsCard（纯白底上的玻璃遮罩）")
        XCTAssertFalse(settings.contains(".formStyle(.grouped)"),
                       "分组表单的卡片投影正是这次要去掉的东西，不许退回 Form")
        XCTAssertFalse(settings.contains("FFSettingsSection"),
                       "设置页不该再用向导那套 FFSettingsSection")
        XCTAssertFalse(settings.contains("NASSourceCard"),
                       "每台 NAS 一张大卡片的写法已撤下")

        let chrome = codeOnly(try appSource("SettingsChrome.swift"))
        XCTAssertTrue(chrome.contains("SettingsCardSurface"),
                      "卡片表面要收在 SettingsChrome 里")
        XCTAssertTrue(chrome.contains("SettingsSurface.style(isDark:"),
                      "浅色/深色两套表面必须问 Core 要，不许在视图里拍脑袋")
        XCTAssertEqual(settings.components(separatedBy: "SettingsCardSurface()").count - 1, 0,
                       "设置页只许用 SettingsCard，不要自己拼表面")
    }

    func testSettingsCardUsesTheSameGlassAsTheSearchModules() throws {
        let chrome = codeOnly(try appSource("SettingsChrome.swift"))
        guard let surface = braceBlock(after: "struct SettingsCardSurface", in: chrome) else {
            return XCTFail("缺少 SettingsCardSurface")
        }
        XCTAssertTrue(surface.contains("glassEffect(.regular"),
                      "浅色卡片要用与搜索模块同一套 Liquid Glass")
        XCTAssertTrue(surface.contains("clipShape"),
                      "★ 玻璃自带的外阴影必须裁掉，否则卡片边缘发灰")
        XCTAssertTrue(surface.contains("style.cardRadius"), "圆角取策略里的值，不在视图里另写")
        XCTAssertFalse(surface.contains("cornerRadius: 12"), "圆角不许在视图里拍脑袋")
        XCTAssertTrue(chrome.contains("SearchGlass.isAvailable && !reduceTransparency"),
                      "「降低透明度」打开时不铺真玻璃（与搜索区同一条规矩）")
    }

    func testWizardSectionFollowsTheSettingsCardShape() throws {
        let components = codeOnly(try appSource("FFComponents.swift"))
        guard let section = braceBlock(after: "struct FFSettingsSection", in: components) else {
            return XCTFail("缺少 FFSettingsSection")
        }
        XCTAssertTrue(section.contains("SearchModuleLayout.moduleRadius"),
                      "向导卡片圆角要跟搜索模块同值（不许再写 12）")
        XCTAssertTrue(section.contains("glassEffect(.regular"),
                      "向导卡片与设置页同一句玻璃")
        XCTAssertTrue(section.contains("clipShape"), "同样要裁掉玻璃自带的外阴影")
        XCTAssertTrue(section.contains("reduceTransparency"),
                      "降低透明度时不铺真玻璃")
        XCTAssertFalse(section.contains("cornerRadius: 12"), "12 圆角已撤掉")
    }

    func testSearchFieldAndResultsLiveInTwoSeparateWindows() throws {
        let page = codeOnly(try appSource("SearchView.swift"))
        XCTAssertTrue(page.contains("SearchFieldModule("), "搜索框那一块要装搜索框模块")
        XCTAssertFalse(page.contains("SearchResultsModule("),
                       "★ 结果已经搬进自己的窗口；页面里再排一块就等于又绑回同一个窗口")
        XCTAssertFalse(page.contains("LazyVStack"), "结果列表属于结果模块，不许写回页面")
        XCTAssertFalse(page.contains("SearchGlassLens"), "遮罩属于结果模块")
        XCTAssertFalse(page.contains("searchModuleSurface"),
                       "模块表面由模块自己画；页面再画一层就又是「一块大玻璃」")

        let resultsPage = codeOnly(try appSource("SearchResultsPanel.swift"))
        XCTAssertTrue(resultsPage.contains("SearchResultsModule("), "结果那一块要装结果模块")
        XCTAssertFalse(resultsPage.contains("SearchFieldModule("),
                       "两块窗口各住各的模块，不许互相装")

        let controller = codeOnly(try appSource("SearchPanelController.swift"))
        let resultsController = codeOnly(try appSource("SearchResultsPanel.swift"))
        XCTAssertTrue(controller.contains("panel.isMovableByWindowBackground = true"),
                      "★ 搜索框仍是唯一能带动整体移动的把手")
        XCTAssertTrue(resultsController.contains("WindowGroupPolicy.mayDragResultsWindowIndependently"),
                      "★ 结果窗能不能拖必须由 Core 判据决定")
        XCTAssertFalse(resultsController.contains("isMovableByWindowBackground = true"),
                       "★ 未固定结果窗不许声明背景可拖")
        for source in [controller, resultsController] {
            XCTAssertTrue(source.contains("hasShadow = false"),
                          "透明窗口的阴影按窗口矩形画，会把圆角糊成方的")
        }
        XCTAssertTrue(controller.contains("SearchWindowRegistry"),
                      "★ 键盘监视器要知道「两块窗口都算搜索区」，否则点过结果之后键盘就死了")
        XCTAssertTrue(controller.contains("register(field: panel, results: results.panel)"),
                      "两块窗口是**两个实例**：登记表里必须是两个不同的 panel")

        let field = codeOnly(try appSource("SearchFieldModule.swift"))
        XCTAssertTrue(field.contains(".searchModuleSurface("), "搜索框自己就是一块完整玻璃面")
        XCTAssertFalse(field.contains("SearchGlassLens()"),
                       "★ 不许再在搜索框里套第二层胶囊——那正是「四周还有遮罩」的来源")

        let results = codeOnly(try appSource("SearchResultsModule.swift"))
        XCTAssertTrue(results.contains(".searchModuleSurface("), "结果区是一块独立的模块")

        XCTAssertFalse(field.contains("cornerRadius:"), "搜索框不许自己定圆角")
        XCTAssertFalse(results.contains("cornerRadius:"), "结果模块不许自己定圆角")
        XCTAssertTrue(codeOnly(try appSource("SearchGlassChrome.swift")).contains("SearchModuleLayout.moduleRadius"),
                      "模块圆角取自 Core")
    }

    func testClickOutsideIgnoresHiddenWindowsAndDelegatesToCore() throws {
        let controller = codeOnly(try appSource("SearchPanelController.swift"))
        let snapshotBody = try XCTUnwrap(
            braceBlock(after: "private func makeClickOutsideSnapshot", in: controller),
            "找不到 makeClickOutsideSnapshot")
        XCTAssertTrue(snapshotBody.contains("$0.isVisible"),
                      "★ 豁免名单必须逐窗判 isVisible：隐藏窗口的 frame 留在原地不动")
        XCTAssertTrue(snapshotBody.contains("$0.canBecomeKey"),
                      "菜单/提示这类辅助窗口弹出时也「可见」，不许被当成自家窗口")
        XCTAssertTrue(snapshotBody.contains("overlayBlocksDismissal: ScreenOverlayProbe.blocksDismissal("),
                      "★ 截图遮罩（盖满整屏的高层窗口）上不收窗：判据在 Core，探测在 ScreenOverlayProbe")
        XCTAssertTrue(snapshotBody.contains("SearchClickOutside.Snapshot("),
                      "豁免名单必须封进快照，异步判定不许再读实时值")
        XCTAssertFalse(snapshotBody.contains("results.panel.frame"),
                       "★ 结果窗的 frame 不许单独豁免——它收起来之后 frame 不变，"
                       + "正是这条报障的根因")

        let body = try XCTUnwrap(braceBlock(after: "private func dismissIfClickOutside", in: controller),
                                 "找不到 dismissIfClickOutside")
        XCTAssertTrue(body.contains("SearchClickOutside.shouldDismiss(snapshot)"),
                      "判定必须走 Core：App 层再拼一套，两边迟早不一致")
    }

    func testResultsPanelIsFixedSizeAndModuleSurfaceCarriesAnEdge() throws {
        let page = codeOnly(try appSource("SearchResultsPanel.swift"))
        let expanded = try XCTUnwrap(braceBlock(after: "private var expandedHeight", in: page),
                                     "找不到 expandedHeight")
        XCTAssertTrue(expanded.contains("SearchModuleLayout.resultsListHeight"),
                      "结果区高度只能取 Core 的固定值")
        XCTAssertFalse(expanded.contains("results.count"),
                       "★ 高度不许再随结果条数变——那正是切换时侧边栏跳动的原因")
        XCTAssertFalse(expanded.contains("maximumVisibleRows"),
                       "连「min(条数, 最多几行)」也不需要了：一屏固定就是这么多行")
        XCTAssertFalse(page.contains("lastResultsHeight"),
                       "为「搜索中别缩回去」留的那份高度缓存已经没用了；留着高度又变回变量")

        let layout = codeOnly(try appSource("NativeMaterialView.swift"))
        XCTAssertTrue(layout.contains("maximumVisibleRows = SearchModuleLayout.resultsVisibleRows"),
                      "App 侧的「一屏几行」必须引用 Core 的同名常量，不许各存一个数")

        let chrome = codeOnly(try appSource("SearchGlassChrome.swift"))
        guard let surfaceStart = chrome.range(of: "struct SearchModuleSurface") else {
            return XCTFail("找不到 SearchModuleSurface")
        }
        let surface = String(chrome[surfaceStart.lowerBound...])
        guard let clip = surface.range(of: ".clipShape(shape)"),
              let edge = surface.range(of: "overlay { edge(shape) }") else {
            return XCTFail("模块表面必须 clipShape 之后再画描边")
        }
        XCTAssertLessThan(clip.lowerBound, edge.lowerBound,
                          "★ 描边要画在裁剪**之后**：画在背景里会被圆角剪掉，白底上等于没画")
        XCTAssertTrue(surface.contains("SearchGlassEdge.outer(dark: isDark)"),
                      "外描边必须按深浅外观取 Core 的值（白底上得是深色线）")
        XCTAssertTrue(surface.contains("allowsHitTesting(false)"),
                      "描边是表面的一部分，参与命中测试就又拖不动窗口了")
        XCTAssertTrue(chrome.contains("init(glassStroke stroke: SearchGlassEdge.Stroke)"),
                      "Core 的描边取值要有唯一的颜色换算入口")
    }

    func testTypeBarLivesAtTheTopOfTheResultsModule() throws {
        let toolbar = codeOnly(try appSource("SearchResultsToolbar.swift"))
        XCTAssertTrue(toolbar.contains("SearchTypeBar.entries"),
                      "★ 类型清单只能来自 Core（`SearchTypeBar`）：各写一份就会「条上有压缩包、别处没有」")
        XCTAssertTrue(toolbar.contains("SearchTypeBar.selectedID("),
                      "选中的是哪一段也由 Core 判定")
        XCTAssertTrue(toolbar.contains("selectType("), "点某一段要回调出去")
        XCTAssertTrue(toolbar.contains("canPin"), "工具条右侧还有「钉住」")

        let results = codeOnly(try appSource("SearchResultsModule.swift"))
        XCTAssertTrue(results.contains("SearchResultsToolbar("),
                      "★ 类型条必须长在结果模块里（用户：「搜索结果顶部文件类型」）")
        let body = try XCTUnwrap(braceBlock(after: "var body: some View {", in: results))
        guard let toolbarCall = body.range(of: "SearchResultsToolbar(") else {
            return XCTFail("结果模块的 body 里没有工具条")
        }
        guard let sidebarCall = body.range(of: "SearchResultsSidebar(") else {
            return XCTFail("结果模块的 body 里没有侧边栏")
        }
        XCTAssertLessThan(toolbarCall.lowerBound, sidebarCall.lowerBound,
                          "类型条在**顶部**：它必须排在「侧边栏 + 结果」那一行之前")

        let field = codeOnly(try appSource("SearchFieldModule.swift"))
        XCTAssertFalse(field.contains("SearchTypeBar"),
                       "★ 类型条已经从搜索框模块搬走，不许留副本")
        XCTAssertFalse(field.contains("SearchModuleLayout.typeBarHeight"),
                       "高度也随之搬走：搜索框模块只剩输入行")

        let page = codeOnly(try appSource("SearchView.swift"))
        XCTAssertTrue(page.contains("SearchFieldModule.height("),
                      "页面必须调用模块的高度算法，不许各写一份")
        let resultsPage = codeOnly(try appSource("SearchResultsPanel.swift"))
        let content = try XCTUnwrap(braceBlock(after: "private var contentModuleHeight", in: resultsPage))
        XCTAssertTrue(content.contains("SearchModuleLayout.typeBarHeight"),
                      "★ 类型条高度必须算进结果模块，否则它会被模块底边裁掉一半")

        XCTAssertTrue(field.contains("Button(action: openSettings)"),
                      "品牌图标必须接 openSettings")
        XCTAssertTrue(field.contains("let openSettings: () -> Void"),
                      "打开设置由外部注入：视图不许自己去抓 SettingsWindow")
        XCTAssertFalse(field.contains("accessibilityHidden(true)"),
                       "图标是入口，不许对读屏隐藏")
    }

    func testPinnedResultsWindowStaysOnTopAndClosesWithCommandW() throws {
        let pinned = codeOnly(try appSource("PinnedResultsWindow.swift"))
        XCTAssertTrue(pinned.contains("panel.level = .floating"),
                      "钉住必须置顶：用户切到别的 App 之后还要看得见")
        XCTAssertTrue(pinned.contains("hidesOnDeactivate = false"),
                      "★★ 钉住的窗口不许跟着 App 一起藏起来（NSPanel 默认会藏）")
        XCTAssertTrue(pinned.contains(".canJoinAllSpaces"),
                      "切 Space 时也要跟着，否则「钉住」只在当前桌面成立")
        XCTAssertTrue(pinned.contains("WindowGroupPolicy.mayDragResultsWindowIndependently"),
                      "★ 钉住后的快照窗是唯一允许独立拖的结果窗，判据走 Core")
        XCTAssertTrue(pinned.contains("charactersIgnoringModifiers?.lowercased() == \"w\""),
                      "⌘W 必须真的被处理：无标题栏窗口的 performClose 只会响一声")
        XCTAssertTrue(pinned.contains("close(id)"), "⌘W 要关掉当前那块窗口本身")
        XCTAssertTrue(pinned.contains("snapshot.rows(fileType: fileType, location: location)"),
                      "窗口内容是**快照**的行（再按两个限定就地筛），不许直接绑 model.results")
        XCTAssertFalse(pinned.contains("model.results"),
                       "★ 盯着 model.results 的话，下一组搜索一来这块窗口里的内容就跟着变了")

        XCTAssertTrue(pinned.contains("SearchResultsToolbar("),
                      "钉住的窗口顶部要有类型条")
        XCTAssertTrue(pinned.contains("SearchResultsSidebar("),
                      "钉住的窗口左侧要有位置侧边栏")
        XCTAssertTrue(pinned.contains("initialValue: snapshot.fileType"),
                      "初始选中项 = 钉住那一刻的类型限定，否则一开出来就被重置成「全部」")
        XCTAssertTrue(pinned.contains("initialValue: snapshot.location"),
                      "位置同理")
        XCTAssertTrue(pinned.contains("let height: CGFloat"),
                      "窗口高度由开窗时算一次传进来，视图不许再自己按行数算")
        XCTAssertFalse(pinned.contains("SearchPanelSizing"),
                       "★ 钉住窗里不许再有尺寸同步：上屏后改尺寸就是「跳一下」的来源")
        XCTAssertTrue(pinned.contains("snapshot.windowHeight(rowCount: snapshot.rows.count"),
                      "开窗高度要按**快照本身的行数**算：按筛后行数算时，筛到 0 行窗口会塌成一行")
        XCTAssertFalse(pinned.contains("windowHeight(rowCount: snapshot.rows(fileType:"),
                       "★ 不许按「钉住那一刻筛完剩几行」算高度（那是把筛选结果当成这批的规模）")

        let core = codeOnly(try coreSource("PinnedResults.swift"))
        XCTAssertTrue(core.contains("public let rows: [SearchResult]"),
                      "快照要把行抄下来（不是下标、不是引用）")
        XCTAssertTrue(core.contains("windowHeight(rowCount: Int, rowHeight: CGFloat)"),
                      "窗口高度必须由快照行数算出来：算不出来就会被切掉最后一行")
        XCTAssertTrue(core.contains("public let fileType: SearchFileTypeCatalog.FileType?"),
                      "快照要记住类型限定，否则窗口一开出来就把它抹掉了")
        XCTAssertTrue(core.contains("public let location: SearchTarget"),
                      "位置限定同理")

        let modelCode = try appModelCode()
        let pin = try XCTUnwrap(braceBlock(after: "func pinCurrentResults()", in: modelCode))
        let snapshot = try XCTUnwrap(pin.range(of: "currentPinnedResults()"))
        let clear = try XCTUnwrap(pin.range(of: "clearSearchSession()"))
        XCTAssertLessThan(snapshot.lowerBound, clear.lowerBound,
                          "★ 顺序不能反：先取快照再清空，否则钉出来是一块 0 项的玻璃")
        XCTAssertTrue(pin.contains("focusFlashFindField"),
                      "★ 钉完要把键盘交回搜索框：用户是在结果窗里点的图钉，那块窗口马上消失")

        XCTAssertTrue(modelCode.contains("func openPinned("),
                      "钉住的行要能打开：解析入口必须是快照版（不要求还在 results 里）")
    }

    func testDemoPinKeepsRealQueryBeforeTour() throws {
        let code = try appModelCode()
        let pin = try XCTUnwrap(braceBlock(after: "func pinCurrentResults()", in: code),
                                "取不到 pinCurrentResults()，本条断言失去意义")
        let gate = try XCTUnwrap(pin.range(of: "if !tourDemoActive"),
                                 "演示钉住必须识别 tourDemoActive，否则会清掉导览前的查询词")
        let clear = try XCTUnwrap(pin.range(of: "clearSearchSession()"),
                                  "真实钉住仍要清会话，不许把这一句删掉")
        XCTAssertLessThan(gate.lowerBound, clear.lowerBound,
                          "clearSearchSession 必须写在演示态闸门之后（被它保护）")
        XCTAssertTrue(pin.contains("focusFlashFindField"),
                      "键盘交回搜索框的动作仍在，不能因修这一处被顺手删掉")
    }

    func testTourRestoresTokenBarAfterExit() throws {
        let code = try appModelCode()
        let enter = try XCTUnwrap(braceBlock(after: "func enterTourDemo()", in: code),
                                  "取不到 enterTourDemo()，本条断言失去意义")
        let exit = try XCTUnwrap(braceBlock(after: "func exitTourDemo()", in: code),
                                 "取不到 exitTourDemo()，本条断言失去意义")
        XCTAssertTrue(enter.contains("tokenBarBeforeTour = tokenBar"),
                      "★ enterTourDemo 必须记下进入前的真实限定，否则导览前已有的限定会丢")
        XCTAssertTrue(enter.contains("tokenBar = .empty"),
                      "演示态本身仍从空限定开始，6 步演出不变")
        XCTAssertTrue(exit.contains("tokenBar = tokenBarBeforeTour"),
                      "★ exitTourDemo 必须还原进入前的真实限定")
        XCTAssertFalse(exit.contains("tokenBar = .empty"),
                       "退出不许再次清空限定——导览前已有的类型/位置限定要回来")
    }

    func testPinnedWindowPlacementNeverCoversTheField() throws {
        let pinned = codeOnly(try appSource("PinnedResultsWindow.swift"))
        XCTAssertTrue(pinned.contains("PinnedWindowPlacement.plan("),
                      "★ 摆位必须走 Core：高度、落点、错开量在一起算，App 层不许再自己写一遍")
        XCTAssertTrue(pinned.contains("PinnedWindowPlacement.frame("),
                      "窗口矩形要用 plan 装好的值（高度是收行后的、above/错开量不被覆盖），App 层不许再自己写一遍")
        XCTAssertFalse(pinned.contains("clamped("),
                       "★★ 纵向夹取会静默把「下方放不下」改成「往上顶、压住搜索框」——那是本 bug 的成因")
        XCTAssertTrue(pinned.contains("clampedX("), "横向还是要夹，别钉到屏幕外")

        let modelCode = try appModelCode()
        let pin = try XCTUnwrap(braceBlock(after: "func pinCurrentResults()", in: modelCode))
        XCTAssertTrue(pin.contains("commitFieldPosition?()"),
                      "★★ 钉住前必须先把当前位置认作 home，否则回位会把搜索框挪回旧位置")
        XCTAssertTrue(pin.contains("SearchWindowRegistry.shared.fieldFrame"),
                      "★★ 锚点要用**当前位置**：钉住窗要接替用户正看着的那块结果窗")
        XCTAssertFalse(pin.contains("homeFieldFrame?()"),
                       "锚点不许再只认旧 home：抬升之后它与屏幕上的实际位置差几百点")
    }

    func testHorizontalClampPicksScreenByTheWholeWindowFrame() throws {
        let pinned = codeOnly(try appSource("PinnedResultsWindow.swift"))
        let body = try XCTUnwrap(braceBlock(after: "private func clampedX(", in: pinned),
                                  "取不到 clampedX() 的函数体，本条断言失去意义")
        XCTAssertTrue(body.contains("y: y"), "选屏要用真实 y 拼矩形：\(body)")
        XCTAssertFalse(body.contains("y: 0"),
                       "★ 别再把 y 硬写成 0 —— 副屏纵向错开时选屏会回落到主屏，窗口被拉走")
        XCTAssertTrue(body.contains("NSScreen.screens"), "候选屏来自 NSScreen.screens")
    }

    func testResultsLayoutLiftsTheFieldInsteadOfCoveringIt() throws {
        let controller = codeOnly(try appSource("SearchPanelController.swift"))
        XCTAssertTrue(controller.contains("SearchWindowLift.plan("),
                      "★ 几何必须走 Core：App 层再算一遍就是第二份真相")
        XCTAssertTrue(controller.contains("homeOrigin"),
                      "要被抬起来的那个窗口必须记住「用户设定的位置」，否则放不下去也回不来")
        let hidePanel = try XCTUnwrap(braceBlock(after: "model.hidePanel = ", in: controller),
                                      "找不到 model.hidePanel")
        XCTAssertTrue(hidePanel.contains("snapHome()"),
                      "★ 收窗时先回到设定位置（用户：「关闭的时候会跳到设定好的位置」）")
        let snap = try XCTUnwrap(braceBlock(after: "private func snapHome()", in: controller))
        XCTAssertTrue(snap.contains("panel.setFrame(frame, display: false)"),
                      "回位不用动画：收窗时那一段动画根本看不见")
        let layout = try XCTUnwrap(braceBlock(after: "private func layoutForResults(", in: controller))
        XCTAssertFalse(layout.contains("!results.userMoved"),
                       "★ 未固定时两窗联动，不许再用 userMoved 阻止自动摆位（2026-11-08 新契约）")
        XCTAssertTrue(layout.contains("results.place("),
                      "★ 每条分支都必须真的摆结果窗：放得下也得摆（plan 已改成永远有解）")
        XCTAssertFalse(layout.contains("guard let plan = SearchWindowLift.plan("),
                       "★ plan 不许再用可选类型：拿到 nil 就只剩「回位」一条路，结果没人摆")

        let results = codeOnly(try appSource("SearchResultsPanel.swift"))
        XCTAssertFalse(results.contains("visible.minY + 12"),
                       "★ 结果窗不许自己往上顶：抬的是搜索框，不是结果")
        XCTAssertFalse(results.contains("align(under:"), "摆位入口只有一个（协调者算好传进来）")
        XCTAssertTrue(results.contains("func place("), "结果窗只接受算好的 frame")
    }

    func testDarkGlassIsDarkerThanTheSystemDefault() throws {
        let chrome = codeOnly(try appSource("SearchGlassChrome.swift"))
        XCTAssertTrue(chrome.contains("SearchGlassTint.alpha(dark: isDark)"),
                      "底色取值必须来自 Core（视图里写 0.28 这种数没人能回归）")
        XCTAssertTrue(chrome.contains("SearchBackdropBlur("),
                      "浅色必须是**背景高斯模糊**（用户 2026-10-30 原话），不是又一层玻璃")
    }

    func testHoverVeilIsVisibleWithoutWashingOutTheContent() throws {
        let chrome = codeOnly(try appSource("SearchGlassChrome.swift"))
        XCTAssertTrue(chrome.contains(".searchHoverVeil(shape: shape, isDark: isDark)"),
                      "两块模块都必须挂上悬停涂层（搜索框与结果块）")
        let veil = codeOnly(try appSource("SearchHoverVeil.swift"))
        XCTAssertTrue(veil.contains("allowsHitTesting(false)"),
                      "★ 涂层一旦参与命中测试，模块空白处就拖不动窗口了（10-28 老坑）")
        XCTAssertTrue(veil.contains("onContinuousHover"),
                      "要高光跟着光标走，`onHover` 只给一个布尔")
        XCTAssertTrue(veil.contains(".clipShape(shape)"),
                      "★ 光晕必须裁到模块圆角里，否则移到边缘就露到圆角外")
        XCTAssertFalse(veil.contains("ZStack"),
                       "★ 光晕要 `overlay` 叠（不参与父尺寸），用 `ZStack` 会把膜撑高 8 倍")
        for dark in [true, false] {
            XCTAssertGreaterThan(SearchGlassVeil.filmAlpha(dark: dark), 0,
                                 "整块膜必须看得见（否则「鼠标进来了」根本察觉不到）")
            XCTAssertLessThan(SearchGlassVeil.filmAlpha(dark: dark), 0.2,
                              "膜压在所有文字上，浓一点就像发了霉")
            XCTAssertGreaterThan(SearchGlassVeil.specularAlpha(dark: dark), 0,
                                 "高光是「液态」感的全部来源，不能为 0")
            XCTAssertLessThan(SearchGlassVeil.specularAlpha(dark: dark), 0.4,
                              "高光过亮会把底下的结果标题洗掉")
        }
        XCTAssertGreaterThan(SearchGlassVeil.fade, 0, "要有淡入，不能硬切")
        XCTAssertLessThan(SearchGlassVeil.fade, 0.4, "悬停反馈慢半拍就像卡了")
    }

    func testStatusBarOffersContinueSearchOnlyWhileCandidatesRemain() throws {
        let bar = codeOnly(try appSource("SearchStateView.swift"))
        XCTAssertTrue(bar.contains("SearchResultLimit.continueTitle"),
                      "按钮文案取自 Core，界面不许另写一句")
        let button = try XCTUnwrap(braceBlock(after: "if canShowMore, let showMore", in: bar))
        XCTAssertTrue(button.contains("Button(action: showMore)"),
                      "★ 没有点击动作的按钮等于没做")

        let results = codeOnly(try appSource("SearchResultsModule.swift"))
        XCTAssertTrue(results.contains("model.canShowMoreResults"),
                      "按钮的可见性必须问模型（池子里还有没有），不许写死 true")
        XCTAssertTrue(results.contains("model.showMoreResults()"),
                      "点击要接到模型上那条「再放一批」")

        let core = codeOnly(try coreSource("SearchResultLimit.swift"))
        XCTAssertTrue(core.contains("public static let step = perSearch"),
                      "步长与首批同值，且只在这一处出现")
        XCTAssertFalse(results.contains("200"),
                       "界面不许再写死 200：调大调小只改 Core")
    }

    func testModuleSurfaceDoesNotSwallowWindowDrag() throws {
        let chrome = codeOnly(try appSource("SearchGlassChrome.swift"))
        let surface = try XCTUnwrap(braceBlock(after: "struct SearchModuleSurface", in: chrome))
        XCTAssertTrue(surface.contains(".allowsHitTesting(false)"),
                      "★ 表面必须 allowHitTesting(false)，否则整块面板拖不动")
        let background = try XCTUnwrap(surface.range(of: ".background {"))
        let clip = try XCTUnwrap(surface.range(of: ".clipShape("))
        let hit = try XCTUnwrap(surface.range(of: ".allowsHitTesting(false)"))
        XCTAssertLessThan(background.lowerBound, hit.lowerBound,
                          "命中测试要让在表面（background）上")
        XCTAssertLessThan(hit.lowerBound, clip.lowerBound,
                          "★ 表面在 clipShape 之前就铺好了：这一句必须在两者之间")

        let panel = codeOnly(try appSource("SearchPanelController.swift"))
        XCTAssertTrue(panel.contains("isMovableByWindowBackground = true"),
                      "面板本身仍要声明「可以拖背景」，两条缺一不可")
    }

    func testResultsModuleHasASidebarWithAnimatedPageSwitch() throws {
        let results = codeOnly(try appSource("SearchResultsModule.swift"))
        XCTAssertTrue(results.contains("SearchResultsSidebar("),
                      "侧边栏要挂在结果模块里（模块 = 一列侧边栏 + 结果页）")
        XCTAssertTrue(results.contains("model.sidebarEntries"),
                      "★ 侧边栏必须吃 AppModel 那份位置候选（与 `\\` 面板同源），不许自己列一遍")
        XCTAssertTrue(results.contains(".transition(pageTransition)"),
                      "★ 只有 `.id()` 不叫页面切换：没有 transition 就是原地刷新")
        XCTAssertTrue(results.contains("pageID"),
                      "页标识要有一个明确的来源（当前位置），不许另立一份 @State")

        let sidebarCode = codeOnly(try appSource("SearchResultsSidebar.swift"))
        XCTAssertTrue(results.contains("SearchModuleLayout.sidebarWidth") ||
                      sidebarCode.contains("SearchModuleLayout.sidebarWidth"),
                      "侧边栏宽度取自 Core（与模块圆角同一个出处）")

        let sidebar = sidebarCode
        XCTAssertFalse(sidebar.contains("\"全部位置\""),
                       "侧边栏不许自己写死「全部位置」那一行：条目全部来自 SearchSidebar.entries")
        XCTAssertTrue(sidebar.contains("matchedGeometryEffect"),
                      "选中底要会滑动（抽屉感就靠这一口气：瞬移看起来像两个列表）")
        XCTAssertTrue(sidebar.contains("select("),
                      "点一行要回调出去，由 AppModel 统一换算成位置限定")

        XCTAssertTrue(sidebar.contains("SearchSidebar.subtitleRows"),
                      "★ 副标题该不该画必须问 Core（subtitleRows）：视图自己分组就会重新丢掉同源第二行")
        XCTAssertFalse(sidebar.contains("groupStarts"),
                       "「同源只在组首行写一次」已废弃：它会把第二行的来源名与「未连接」一起省掉")
    }

    func testSearchResultsUseASlidingGlassLensInsteadOfListSelection() throws {
        let results = codeOnly(try appSource("SearchResultsModule.swift"))
        XCTAssertFalse(results.contains("List(visibleResults, selection:"),
                       "★ 结果列表不许再用 List：系统选中蓝与「改不成玻璃」是同一条根因")
        XCTAssertTrue(results.contains("LazyVStack"),
                      "结果区改用 LazyVStack（行高固定，第 N 行 = N × 行高）")
        XCTAssertTrue(results.contains("SearchGlassLens()"),
                      "遮罩必须是那一块共用的玻璃")
        XCTAssertTrue(results.contains("lensPosition:"),
                      "列表要把遮罩位置传给每一行（缩放由行内的文字块算）")

        let page = codeOnly(try appSource("SearchView.swift"))
        XCTAssertTrue(page.contains("SearchGlass.style(reduceTransparency:"),
                      "玻璃 / 老方案的判定只能问 Core")
        XCTAssertTrue(page.contains("@Environment(\\.accessibilityReduceTransparency)"),
                      "★ 辅助功能「降低透明度」必须参与判定，否则玻璃会绕过无障碍设置")

        let row = codeOnly(try appSource("SearchResultRow.swift"))
        XCTAssertTrue(row.contains("lensPosition"), "行要知道遮罩在哪，才能算自己的缩放")
        XCTAssertTrue(row.contains("searchLensMagnification("),
                      "缩放挂在文字块上，不是整行")

        let chrome = codeOnly(try appSource("SearchGlassChrome.swift"))
        XCTAssertTrue(chrome.contains(".selectedContentBackgroundColor"),
                      "老方案的选中蓝要用系统色")
        XCTAssertTrue(chrome.contains(".quaternaryLabelColor"),
                      "老方案的悬停灰要用系统色")
        XCTAssertTrue(chrome.contains("#available(macOS 26.0, *)"),
                      "玻璃调用必须有运行期门")
        XCTAssertTrue(chrome.contains("#if compiler(>=6.2)"),
                      "玻璃调用必须有编译期门（旧工具链要编得过）")
    }

    func testSelectedRowInkTracksTheLensAndComesFromCore() throws {
        let row = codeOnly(try appSource("SearchResultRow.swift"))
        XCTAssertTrue(row.contains("resultInk(position: lensPosition"),
                      "★ 染色要跟着遮罩位置走：换成一个布尔，遮罩还在路上时字就全蓝了")
        XCTAssertTrue(row.contains("presence: lensPresence"),
                      "遮罩淡出时整行要一起退色")
        XCTAssertFalse(row.contains("Color.blue"),
                       "视图里不许写死蓝：天蓝/深蓝两档与过渡曲线都在 Core（`SearchSelectionInk`）")

        let nameBlock = braceBlock(after: "private var nameLabel", in: row) ?? ""
        XCTAssertTrue(nameBlock.contains("resultInk("), "标题要染")
        XCTAssertFalse((braceBlock(after: "private var pathText", in: row) ?? "").contains("resultInk("),
                       "路径不染")

        let ink = codeOnly(try appSource("ResultInk.swift"))
        XCTAssertTrue(ink.contains("SearchSelectionInk.ink(rowDistance:"),
                      "曲线只能问 Core")
        XCTAssertTrue(ink.contains("AnimatablePair(position, presence)"),
                      "★ 遮罩位置必须在 animatableData 里，否则颜色是硬切（`Color` 不是 Animatable）")

        let module = codeOnly(try appSource("SearchResultsModule.swift"))
        XCTAssertTrue(module.contains("lensPresence: style == .glass && lensVisible ? 1 : 0"),
                      "★ 「遮罩在不在」不能和「许不许动」共用一个入参，否则开了"
                      + "「减少动态效果」字就不变蓝了")
        XCTAssertTrue(module.contains("lensActive: style == .glass && lensVisible && !reduceMotion"))

        let chrome = codeOnly(try appSource("SearchGlassChrome.swift"))
        XCTAssertTrue(chrome.contains("SearchGlassEdge.lensRim(dark: isDark)"),
                      "遮罩边缘的色散环取值来自 Core")
        XCTAssertTrue(chrome.contains("SearchGlassEdge.lensSpecular(dark: isDark)"),
                      "遮罩上的柔光取值来自 Core")
    }

    func testSourcesPaneIsGoneFromTheView() throws {
        let settings = codeOnly(try appSource("SettingsView.swift"))
        XCTAssertFalse(settings.contains("case .sources"),
                       "视图里不该再有「搜索来源」这条分支")
        XCTAssertFalse(settings.contains("var sourcesPane"),
                       "旧的 sourcesPane 已并入搜索页")
        XCTAssertFalse(settings.contains("var sourcesList"),
                       "旧的 sourcesList 已并入搜索页")
        XCTAssertTrue(settings.contains("var searchPane"),
                      "搜索页需要承载「列表 / 来源详情」两种形态")
    }

    func testTopLevelNavigationIsASlidingGlassPicker() throws {
        let settings = codeOnly(try appSource("SettingsView.swift"))
        XCTAssertTrue(settings.contains("SettingsPanePicker(selection: $pane)"),
                      "一级导航要用 SettingsPanePicker（玻璃分段控件）")
        for gone in ["NavigationSplitView", ".listStyle(.sidebar)",
                     "navigationSplitViewColumnWidth", "List(selection: $pane)"] {
            XCTAssertFalse(settings.contains(gone),
                           "侧栏的 \(gone) 已随导航收敛撤掉")
        }

        let chrome = codeOnly(try appSource("SettingsChrome.swift"))
        guard let picker = braceBlock(after: "struct SettingsPanePicker", in: chrome) else {
            return XCTFail("缺少一级导航的 SettingsPanePicker")
        }
        XCTAssertTrue(picker.contains("ForEach(SettingsPane.allCases) { item in"),
                      "四页必须由 Core 的 SettingsPane 遍历出来，不许在视图里另写一份")
        XCTAssertTrue(picker.contains("settings-nav-"),
                      "每一段都要挂 settings-nav- 标识，键盘导航与 VoiceOver 靠它定位")
        XCTAssertTrue(picker.contains(".accessibilityLabel(\"设置页面\")"),
                      "控件的用途对 VoiceOver 要说得出来（原来靠 Picker 的标签）")
        XCTAssertTrue(picker.contains(".accessibilityAddTraits(isSelected ? [.isSelected] : [])"),
                      "选中态要作为无障碍状态播报，不能只靠颜色")
        XCTAssertTrue(picker.contains("matchedGeometryEffect"),
                      "★ 选中块要**滑**过去：同一块玻璃在四段之间移动，这才是「动态玻璃」")
        XCTAssertTrue(picker.contains("glassEffect"),
                      "选中块要是玻璃，不是一块白底方块")
        XCTAssertTrue(picker.contains("accessibilityReduceMotion"),
                      "「减少动态效果」打开时不许还滑：这一档系统设置里也是直接落位")
        XCTAssertFalse(picker.contains("Image(systemName:"),
                      "四页的页名自带解释，分段上不必再摆图标")
        XCTAssertTrue(picker.contains(".padding(.horizontal, 26)"),
                      "段与段之间要拉开：每一段自己带 26pt 左右留白")
    }

    func testSourceListLivesInsideTheSearchPage() throws {
        let settings = codeOnly(try appSource("SettingsView.swift"))
        XCTAssertTrue(settings.contains("model.nasSources"),
                      "搜索页要列出已有来源")
        XCTAssertTrue(settings.contains("add-search-source"),
                      "「添加搜索来源」入口要跟着一起进来")
        XCTAssertTrue(settings.contains("SettingsCard(\"网络存储\")"),
                      "来源列表在搜索页里用一个「网络存储」分段")
        XCTAssertFalse(settings.contains("Text(\"此 Mac\")"),
                       "「此 Mac」那一行与「本地搜索范围」重复，合并后不该还在")
    }


    private func clientFile(_ path: String) throws -> String {
        try String(contentsOf: packageRoot.appendingPathComponent(path), encoding: .utf8)
    }

    func testInfoPlistDeclaresTheBonjourServicesWeBrowse() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("Resources/Packaging/Info.plist"))
        let raw = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        let plist = try XCTUnwrap(raw as? [String: Any], "Info.plist 解析失败：顶层不是字典")
        let services = try XCTUnwrap(plist["NSBonjourServices"] as? [String],
                                     "NSBonjourServices 解析出来不是字符串数组")
        for type in NetworkDiscovery.browsedServiceTypes {
            XCTAssertTrue(services.contains(type), "Info.plist 里缺少代码实际浏览的服务类型：\(type)")
        }
        let usage = try XCTUnwrap(plist["NSLocalNetworkUsageDescription"] as? String,
                                  "NSLocalNetworkUsageDescription 必须是字符串")
        XCTAssertFalse(usage.isEmpty, "访问局域网要有用途说明，系统弹窗里会显示给用户")
    }

    func testPreviewEvidenceFacilitiesAreExcludedFromReleaseBuilds() throws {
        let file = try clientFile("Sources/FlashFind2App/DebugSupport/PreviewInteractionValidation.swift")
        let lines = file.split(separator: "\n", omittingEmptySubsequences: false)
            .map { String($0).trimmingCharacters(in: .whitespaces) }
        XCTAssertEqual(lines.first, "#if DEBUG",
                       "证据采集设施整个文件必须包在 #if DEBUG 里，否则会一起进 Release 包")
        XCTAssertEqual(lines.last { !$0.isEmpty }, "#endif",
                       "文件末尾必须收 #endif")

        let stale = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/FlashFind2App/PreviewInteractionValidation.swift")
        XCTAssertFalse(FileManager.default.fileExists(atPath: stale.path),
                       "旧位置的 PreviewInteractionValidation.swift 还在，隔离未生效")

        var offenders: [String] = []
        for url in try appSwiftFiles() {
            let text = try String(contentsOf: url, encoding: .utf8)
            let raw = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            let code = raw.map { $0.trimmingCharacters(in: .whitespaces) }
            for (offset, line) in code.enumerated() where line.contains("PreviewInteractionValidation.run(") {
                if !isGuardedByDebug(at: offset, in: code, raw: raw) {
                    offenders.append("\(url.lastPathComponent):\(offset + 1)")
                }
            }
        }
        XCTAssertEqual(offenders, [],
                       "这些调用点不在 #if DEBUG 块内，Release 构建会失败或把取证代码带进正式包：\(offenders)")
    }

    private func appSwiftFiles() throws -> [URL] {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let dir = root.appendingPathComponent("Sources/FlashFind2App")
        guard let enumerator = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil) else {
            return []
        }
        return enumerator.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
    }

    private func isGuardedByDebug(at index: Int, in code: [String], raw: [String]) -> Bool {
        var depth = 0
        var cursor = index - 1
        while cursor >= 0 {
            let text = raw[cursor]
            let trimmed = code[cursor]
            if trimmed.hasPrefix("//") { cursor -= 1; continue }
            if trimmed.hasPrefix("#endif") { depth += 1 }
            else if trimmed.hasPrefix("#if") {
                if depth == 0 { return trimmed == "#if DEBUG" }
                depth -= 1
            }
            _ = text
            cursor -= 1
        }
        return false
    }

    func testWizardWiresUpNearbyDevicesWithoutAutoConnecting() throws {
        let wizard = codeOnly(try appSource("NASSourceWizardView.swift"))
        XCTAssertTrue(wizard.contains("LocalNetworkDiscovery()"),
                      "向导要起一个设备发现器")
        XCTAssertTrue(wizard.contains("NearbyDevicesSheet"),
                      "要有「附近的设备」这个挑选小窗")
        XCTAssertTrue(wizard.contains("model.applyDiscoveredDevice(device)"),
                      "选中设备要交给模型预填")
        XCTAssertTrue(wizard.contains("showingNearbyDevices = false"),
                      "选中之后要自动关窗")
        XCTAssertTrue(wizard.contains("discovery.start(existing: model.nasSources)"),
                      "开窗时要开始发现，并把已有来源传进去标记「已添加」")
        XCTAssertTrue(wizard.contains("discovery.stop()"),
                      "关窗要停掉浏览，不能窗口没了还在收广播")
        XCTAssertFalse(wizard.contains("applyDiscoveredDevice(device)\n                    model.connectDraft"),
                       "选中设备不该自动发起连接")

        let controller = codeOnly(try appSource("NASSourceWizardController.swift"))
        XCTAssertTrue(controller.contains("func applyDiscoveredDevice"),
                      "预填逻辑住在控制器里")
    }

    func testSearchPageDropsDuplicatedSourceControlsAndInternalPolicy() throws {
        let settings = codeOnly(try appSource("SettingsView.swift"))
        for removed in ["搜索本机文件", "NAS 输入规则", "至少输入", "2 个字符"] {
            XCTAssertFalse(settings.contains(removed),
                           "搜索页不该再出现「\(removed)」：来源在来源页管，最少字符数是内部策略")
        }
    }

    func testAboutUsesTheStandardPanelAndIsReachableFromTheStatusMenu() throws {
        let app = codeOnly(try appSource("FlashFind2App.swift"))
        XCTAssertTrue(app.contains("AboutPanel.show()"),
                      "状态栏菜单必须有「关于闪寻」入口（本应用没有可点的菜单栏）")
        XCTAssertTrue(app.contains("orderFrontStandardAboutPanel"),
                      "关于面板用系统的标准面板，不自己画一套")

        let settings = codeOnly(try appSource("SettingsView.swift"))
        XCTAssertFalse(settings.contains("来源统计"),
                       "「关于」页的内容已随页面撤下")
    }

    func testLaunchAtLoginIsReallyWiredAndNoDeveloperNotesRemain() throws {
        let settings = codeOnly(try appSource("SettingsView.swift"))
        XCTAssertFalse(settings.contains("这两项还没有接系统设置"),
                       "界面里不许留着开发状态说明")
        XCTAssertFalse(settings.contains(".disabled(true)"),
                       "不许再摆点了没反应的假开关")
        XCTAssertTrue(settings.contains("model.setLaunchAtLogin"),
                      "「登录时启动」必须写回模型")

        let appModel = try appModelCode()
        XCTAssertTrue(appModel.contains("LaunchAtLogin.set("),
                      "登录项注册必须真的调系统接口")
        let launcher = codeOnly(try appSource("LaunchAtLogin.swift"))
        XCTAssertTrue(launcher.contains("SMAppService.mainApp.register()"),
                      "用 SMAppService 注册登录项")
        XCTAssertTrue(launcher.contains("error.localizedDescription"),
                      "注册失败要把系统给的原因如实返回，不许假装成功")
    }

    func testAdvancedPageKeepsOnlyDiagnosticsAndExperimentalToggle() throws {
        let settings = codeOnly(try appSource("SettingsView.swift"))
        for removed in ["用已保存的密码重连所有 NAS", "刷新已挂载的 SMB 共享",
                        "NAS 搜索等待上限", "nativeSearchTimeoutSeconds"] {
            XCTAssertFalse(settings.contains(removed),
                           "「\(removed)」是维修工具/内部参数，不该出现在产品界面")
        }
        XCTAssertTrue(settings.contains("model.runConnectionDiagnostics()"),
                      "高级页保留一个「运行连接诊断」入口")
        XCTAssertTrue(settings.contains("model.showExperimentalSources"),
                      "实验性来源开关是高级页唯一的新增项")
    }

    func testRequiredActionIsWrittenForEveryProblemPath() throws {
        let appModel = try appModelCode()
        for assignment in ["$0.requiredAction = .login", "$0.requiredAction = .continueSetup",
                           "$0.requiredAction = .retry", "$0.requiredAction = nil"] {
            XCTAssertTrue(appModel.contains(assignment),
                          "缺少这条状态写入：\(assignment)")
        }
    }



    func testCommandInputAndItsPaletteAreGoneEntirely() throws {
        let pkgRoot = URL(fileURLWithPath: (#filePath as NSString).deletingLastPathComponent)
            .deletingLastPathComponent().deletingLastPathComponent()
        let appDir = pkgRoot.appendingPathComponent("Sources/FlashFind2App")
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: appDir.appendingPathComponent("SearchCommandPaletteView.swift").path),
                       "命令面板视图必须删掉，否则它还会被某处引用回来")

        for file in ["AppModel+Search.swift", "AppModel+SearchView.swift",
                     "SearchView.swift", "SearchResultsModule.swift", "SearchKeyboardScope.swift"] {
            guard let code = try? codeOnly(appSource(file)) else { continue }
            for forbidden in ["SearchCommandPaletteView", "isCommandModeActive",
                              "SearchCommandParser", "commandSelection",
                              "commandKeyboardNavigationRevision"] {
                XCTAssertFalse(code.contains(forbidden),
                               "\(file) 里还留着命令模式的痕迹：\(forbidden)")
            }
        }

        let catalog = codeOnly(try coreSource("SearchCommandCatalog.swift"))
        XCTAssertFalse(catalog.contains("SearchCommandParser"),
                       "命令前缀的解析器必须删掉：留着它就随时能被重新接上界面")
        let router = codeOnly(try coreSource("SearchKeyRouter.swift"))
        XCTAssertFalse(router.contains("inCommandMode"),
                       "键盘路由不许再有命令模式这个上下文")
        XCTAssertFalse(router.contains(".commandSubmit"),
                       "键盘路由不许再有「执行命令」这条分支")

        let code = try appModelCode()
        guard let body = braceBlock(after: "func changedQuery(remote: Bool = false, keepLocalResults: Bool = false)", in: code) else {
            return XCTFail("找不到 changedQuery")
        }
        XCTAssertFalse(body.contains("isCommandModeActive"),
                       "输入 `/` 或 `\\` 现在就是普通关键词，不许再短路搜索")
    }


    func testSearchFieldCarriesNoTokenChips() throws {
        let field = codeOnly(try appSource("SearchFieldModule.swift"))
        for forbidden in ["tokenStrip", "deleteToken", "Color.accentColor", "SearchTokenBar"] {
            XCTAssertFalse(field.contains(forbidden),
                           "搜索框不许再画蓝色限定标签：\(forbidden)")
        }
        let rowCode = try body(of: "row", in: field)
        XCTAssertFalse(rowCode.contains("tokens"), "输入行不许再接收限定列表")
        XCTAssertTrue(rowCode.contains("TextField("), "输入行本体必须还在")

        XCTAssertFalse(field.contains("let tokens:"), "不许留下没人用的 tokens 参数")
        XCTAssertFalse(field.contains("let deleteToken:"), "不许留下没人用的 deleteToken 参数")
    }

    func testPermissionReturnRestoresPresentedPreferencesWithoutRebuildingDraft() throws {
        let app = codeOnly(try appSource("FlashFind2App.swift"))
        let reopen = try XCTUnwrap(braceBlock(after: "func applicationShouldHandleReopen(", in: app))
        let restore = try XCTUnwrap(reopen.range(of: "restorePresentedPreferencesWindow("))
        let search = try XCTUnwrap(reopen.range(of: "searchPanel?.show()"))
        XCTAssertLessThan(restore.lowerBound, search.lowerBound,
                          "重开应用必须先恢复设置/登录窗口，不能直接让浮窗抢走焦点")
        let active = try XCTUnwrap(braceBlock(after: "func applicationDidBecomeActive(", in: app))
        XCTAssertTrue(active.contains("restorePresentedPreferencesWindow("))
        XCTAssertTrue(active.contains("searchPanel?.isKeyWindow"), "主动唤起搜索的快捷键不能被设置窗口抢走")
        let windows = codeOnly(try appSource("SettingsWindow.swift"))
        XCTAssertEqual(windows.components(separatedBy: "isPresented = true").count - 1, 2)
        XCTAssertEqual(windows.components(separatedBy: "isPresented = false").count - 1, 4,
                       "设置/向导关闭后必须清除呈现标记，不能在下一次激活时复活")
        let restoreSource = codeOnly(try appSource("WindowRestore.swift"))
        let helper = try XCTUnwrap(braceBlock(after: "func restorePresentedPreferencesWindow(",
                                             in: restoreSource))
        XCTAssertTrue(helper.contains("makeKeyAndOrderFront"))
        XCTAssertFalse(helper.contains("rootView"), "授权返回不能重建表单并清空草稿")
        XCTAssertFalse(helper.contains("cancelDraft"))
        let picker = try XCTUnwrap(braceBlock(after: "func presentedPreferencesWindows(",
                                              in: restoreSource))
        XCTAssertTrue(picker.contains("isMiniaturized"), "不能擅自还原用户主动最小化的窗口")
    }

    func testTokenChipClicksAreGoneButBackspaceStillUndoesOneLimit() throws {
        let field = codeOnly(try appSource("SearchFieldModule.swift"))
        XCTAssertFalse(field.contains("deleteToken"), "点击删限定随标签一起去掉了")

        let model = codeOnly(try appSource("AppModel+Search.swift"))
        XCTAssertFalse(model.contains("var searchTokens"), "视图不再需要限定列表，模型也不许留")
        XCTAssertFalse(model.contains("func deleteSearchToken(_ slot:"),
                       "按槽位删的入口已经没人调了，留着就是死代码")
        XCTAssertTrue(model.contains("slotToRemoveOnBackspace"),
                      "删除键仍要走 Core 的判定（关键词非空时不抢键）")
        XCTAssertTrue(model.contains("func deleteSearchToken()"),
                      "删除键这条入口要留着")

        let view = codeOnly(try appSource("SearchView.swift"))
        XCTAssertFalse(view.contains("model.searchTokens"), "视图不许再读限定列表")
        XCTAssertTrue(view.contains("deleteSearchToken: { model.deleteSearchToken() }"),
                      "键盘删除键仍接到无参那条")
    }


    func testCancelDraftClaimsTeardownOwnershipBeforeItsTaskStarts() throws {
        let source = try appSource("NASSourceWizardController.swift")
        let body = try XCTUnwrap(braceBlock(after: "func cancelDraft()", in: source),
                                 "找不到 cancelDraft 的实现")
        let claim = try XCTUnwrap(body.range(of: "beginTeardown()"), "取消必须认领本轮归属")
        let task = try XCTUnwrap(body.range(of: "Task {"), "取消之后仍要把收尾丢到后台跑")
        XCTAssertTrue(claim.lowerBound < task.lowerBound,
                      "认领必须发生在 Task 之前：晚一步取票号，旧收尾就会把新的编辑认领成自己的")
        XCTAssertTrue(body.contains("ticket: ticket"), "收尾必须带上同步拿到的票号")
        XCTAssertTrue(body.contains("endTeardown()"), "收尾落定后必须摘掉「收尾中」这面旗")
    }

    func testEditSourceWaitsForPendingTeardownBeforeAdoptingLiveSession() throws {
        let source = try appSource("NASSourceWizardController.swift")
        let body = try XCTUnwrap(braceBlock(after: "func editSource(", in: source),
                                 "找不到 editSource 的实现")
        let gate = try XCTUnwrap(body.range(of: "hasPendingTeardown"),
                                 "借活会话之前必须看这台来源上有没有未落定的收尾")
        let drain = try XCTUnwrap(body.range(of: "drainTeardown()"), "有收尾在飞时必须等它落定")
        XCTAssertTrue(gate.lowerBound < drain.lowerBound, "先看再等，顺序不能反")
        XCTAssertTrue(body.contains("adoptLiveSession("),
                      "「借会话 + 复制范围」必须是同一个动作，两条路共用，不许各写一遍")
        XCTAssertTrue(source.contains("private func adoptLiveSession("),
                      "收养逻辑必须有唯一实现")
    }

    func testCommitDraftBindsScopesBeforePersisting() throws {
        let source = try appSource("NASSourceWizardController.swift")
        let body = try XCTUnwrap(braceBlock(after: "func commitDraft()", in: source),
                                 "找不到 commitDraft 的实现")
        let bind = try XCTUnwrap(body.range(of: "bindScopesForCommit("),
                                 "提交前必须先把范围绑定等出结果")
        let save = try XCTUnwrap(body.range(of: "guard saveDraft(rebuildProviders: false)"), "提交要落盘")
        let search = try XCTUnwrap(body.range(of: "changedQuery()"), "提交后要重新搜索")
        XCTAssertTrue(bind.lowerBound < save.lowerBound,
                      "绑定必须排在落盘之前：反过来就是「配置已存、实际没生效」")
        XCTAssertTrue(save.lowerBound < search.lowerBound,
                      "只有配置真的落盘之后才发起搜索")
        XCTAssertFalse(body.contains("try? await provider.selectScopes"),
                       "不许再有「落盘之后才绑定、且丢掉结果」的兜底")
        XCTAssertTrue(body.contains("draftGeneration"),
                      "提交必须认领代次：await 之后要核对这一轮草稿还作数")
        XCTAssertTrue(body.contains("return false"),
                      "绑定失败必须回 false —— 调用方据此不关窗口、不说已保存")
    }

    func testSaveButtonClosesOnlyAfterASavedCommit() throws {
        let view = try appSource("NASSourceWizardView.swift")
        XCTAssertTrue(view.contains("if await model.commitDraft()"),
                      "窗口只能在 commitDraft 回 true（真的保存了）之后关闭")
        XCTAssertFalse(view.contains("model.commitDraft(); NASWizardWindow.shared.close()"),
                       "不许再「点了就关」——绑定失败时那会留下一台配置与实际不一致的来源")
    }

    func testWizardFailureActuallyPromptsForOTP() throws {
        let controller = try appSource("NASSourceWizardController.swift")
        let region = try XCTUnwrap(controller.range(of: "private func finishFailedAttempt("))
        let tail = String(controller[region.lowerBound...])
        let end = tail.range(of: "\n    private func promptForOTPThenReconnect")?.lowerBound
            ?? tail.range(of: "\n    func ")?.lowerBound ?? tail.endIndex
        let body = String(tail[tail.startIndex..<end])
        XCTAssertTrue(body.contains("ConnectionFailureText.otpFailure(error)"),
                      "「要不要动态码」只能由 Core 判定")
        XCTAssertTrue(body.contains("promptForOTPThenReconnect(sourceName: config.displayName, failure: otp)"),
                      "判定成立就必须弹窗并带上失败类型；只写一句状态等于没修")
    }

    func testBothConnectOutcomesApplyTheOTPFlagTuple() throws {
        let appModel = try appModelCode()
        for marker in ["let flags = ConnectionOTPFlags.connected()",
                       "let flags = ConnectionOTPFlags.failed(otpFailure: otp)"] {
            let block = try XCTUnwrap(braceBlock(after: marker, in: appModel))
            XCTAssertTrue(block.contains("$0.needsOTP = flags.needsOTP"), "\(marker)：needsOTP 没写回")
            XCTAssertTrue(block.contains("$0.otpRejected = flags.otpRejected"), "\(marker)：otpRejected 没写回")
        }
    }

    private func braceBlock(after marker: String, in text: String) -> String? {
        guard let markerRange = text.range(of: marker),
              let open = text.range(of: "{", range: markerRange.upperBound..<text.endIndex) else { return nil }
        var depth = 0
        var index = open.lowerBound
        while index < text.endIndex {
            switch text[index] {
            case "{": depth += 1
            case "}":
                depth -= 1
                if depth == 0 { return String(text[open.lowerBound...index]) }
            default: break
            }
            index = text.index(after: index)
        }
        return nil
    }

    func testSettingsChecksLocalSearchStateWhenItAppears() throws {
        let settings = codeOnly(try appSource("SettingsView.swift"))
        guard let appear = braceBlock(after: ".onAppear", in: settings) else {
            return XCTFail("设置界面必须有 onAppear，检查才有触发点")
        }
        XCTAssertTrue(appear.contains("model.refreshLocalSearchAvailability()"),
                      "本机搜索状态的检查要在设置页出现时发起，实际 onAppear 里没有：\(appear)")

        let controller = codeOnly(try appSource("LocalSourceController.swift"))
        XCTAssertFalse(controller.contains("正在检查本机搜索状态"),
                       "不许再摆一句永远等不到结果的「正在检查…」")
        let initial = controller.split(separator: "\n").first {
            $0.contains("localSearchAvailabilityMessage") && $0.contains("=")
        }
        XCTAssertTrue(initial?.contains("\"\"") == true,
                      "提示的初值必须是空（正常态不说话），实际：\(initial ?? "找不到声明")")
    }


    func testOnboardingIsItsOwnWindowNotASettingsPane() throws {
        let window = codeOnly(try appSource("OnboardingWindow.swift"))
        XCTAssertTrue(window.contains("final class OnboardingWindow"), "引导要有自己的窗口类型")
        XCTAssertTrue(window.contains("720") && window.contains("520"),
                      "引导窗口按 720×520 设计（一屏放得下，不用滚动）")
        XCTAssertTrue(window.contains("OnboardingView(model:"), "窗口内容应是引导视图")

        let settings = codeOnly(try appSource("SettingsView.swift"))
        XCTAssertFalse(settings.contains("OnboardingView"),
                       "设置页不许把引导拼进来：两者是「第一次见面」和「已经会用」")
    }

    func testPermissionStepRechecksOnItsOwnInsteadOfAskingTheUser() throws {
        let view = codeOnly(try appSource("OnboardingView.swift"))
        XCTAssertTrue(view.contains("didBecomeActiveNotification"),
                      "回到闪寻时（用户刚从系统设置回来）必须自己重查一次")
        XCTAssertTrue(view.contains("noteAppBecameActive"))
        XCTAssertTrue(view.contains("FullDiskAccess.isGranted"), "状态要现查，不能缓存")
        XCTAssertTrue(view.contains("FullDiskAccess.openSettings()"))
        for forbidden in ["我已经开启", "我已授权", "我已开启", "确认已开启"] {
            XCTAssertFalse(view.contains(forbidden), "不许让用户替程序做检测：\(forbidden)")
        }

        let controller = codeOnly(try appSource("OnboardingController.swift"))
        XCTAssertTrue(controller.contains("activationRevision"),
                      "重查要有一个会变的输入，否则 SwiftUI 不会重算这一页")
    }

    func testRerunOnboardingKeepsConfiguration() throws {
        let appModel = try appModelCode()
        guard let rerun = braceBlock(after: "func restartOnboarding", in: appModel) else {
            return XCTFail("缺少 restartOnboarding")
        }
        XCTAssertTrue(rerun.contains("onboardingStore.rerun()"))
        for forbidden in ["removeSource", "resetGlobalShortcut", "removeLocalFolder", "clearSearchSession"] {
            XCTAssertFalse(rerun.contains(forbidden),
                           "重新运行引导不许顺手重置配置：\(forbidden)")
        }
    }

    func testMenuOffersGuideAndSetupWizardInOneEntry() throws {
        let code = codeOnly(try appSource("FlashFind2App.swift"))
        XCTAssertTrue(code.contains("Button(\"导览与设置向导…\")"),
                      "菜单里只留一个合并后的入口")
        XCTAssertTrue(code.contains("model.presentGuideOrSetup()"),
                      "合并项必须打开二选一")
        for removed in ["重新观看上手导览…", "重新运行设置向导…"] {
            XCTAssertFalse(code.contains(removed), "旧入口不能留：\(removed)")
        }

        let appModel = try appModelCode()
        guard let chooser = braceBlock(after: "func presentGuideOrSetup", in: appModel) else {
            return XCTFail("缺少 presentGuideOrSetup")
        }
        XCTAssertTrue(chooser.contains("TourRunner.shared.start(model: self)"),
                      "二选一里的导览要真的开导览")
        XCTAssertTrue(chooser.contains("restartOnboarding()"),
                      "二选一里的设置向导要真的重跑向导")
    }

    func testOnboardingAvoidsImplementationVocabulary() throws {
        let view = codeOnly(try appSource("OnboardingView.swift"))
        for word in ["DSM", "SMB", "WebDAV", "API", "端口", "QNAP", "威联通", "绿联"] {
            XCTAssertFalse(view.contains(word), "引导页不该出现「\(word)」")
        }
    }

    func testOnboardingUsesSystemControlsNotCustomCards() throws {
        let view = codeOnly(try appSource("OnboardingView.swift"))
        XCTAssertFalse(view.contains("FFSettingsSection"), "引导页不摆自绘卡片段落")
        XCTAssertTrue(view.contains("OnboardingPage"), "各步共用一个页头骨架")
    }



    func testLocalSearchEnabledIsPersistedWheneverTheModeChanges() throws {
        let controller = codeOnly(try appSource("LocalSourceController.swift"))
        guard let setMode = braceBlock(after: "func setLocalSearchMode", in: controller) else {
            return XCTFail("缺少 setLocalSearchMode")
        }
        XCTAssertTrue(setMode.contains("forKey: \"ff2.localEnabled\""),
                      "setLocalSearchMode 也要写 ff2.localEnabled")
        XCTAssertTrue(setMode.contains("forKey: \"ff2.localSearchMode\""))
    }


    func testAboutPanelAndSettingsShareOneVersionSource() throws {
        let app = codeOnly(try appSource("FlashFind2App.swift"))
        guard let about = braceBlock(after: "static func show()", in: app) else {
            return XCTFail("缺少 AboutPanel.show")
        }
        XCTAssertTrue(about.contains("AppVersion.shortVersion"),
                      "关于面板的短版本也要走 AppVersion")
        XCTAssertFalse(about.contains("AppVersion.buildNumber"),
                       "构建号不进界面")
        XCTAssertTrue(about.contains(".version: \"\""),
                      "必须显式把括号里那一段清空，否则系统会填上 CFBundleVersion")
        XCTAssertFalse(about.contains("CFBundleShortVersionString"),
                       "关于面板不该自己再读一次 Bundle 键名")
    }

    func testGeneralPaneChecksForUpdatesThroughCore() throws {
        let settings = codeOnly(try appSource("SettingsView.swift"))
        guard let general = braceBlock(after: "private var generalForm: some View", in: settings) else {
            return XCTFail("缺少通用页")
        }
        XCTAssertTrue(general.contains("SettingsCard(\"关于\")"),
                      "版本和更新应集中在通用页的「关于」")
        XCTAssertTrue(general.contains("AppVersion.current"),
                      "这一节要显示当前版本，用户才知道在跟哪儿比")
        XCTAssertTrue(general.contains("model.checkForUpdates()"),
                      "检查更新按钮要真的接上动作")
        XCTAssertTrue(general.contains("updateResultRow("),
                      "结论要摆在按钮下面，不另开窗口")
        XCTAssertTrue(settings.contains("UpdateCheckText.message(for:"),
                      "结论文案走 Core，不在视图里拼字符串")
        XCTAssertTrue(general.contains("check-for-updates"),
                      "按钮要挂无障碍标识，键盘与 VoiceOver 靠它定位")
        XCTAssertFalse(general.contains("api.github.com"),
                       "仓库地址只能有一处（Core 的 UpdateCheck）")
        XCTAssertFalse(general.contains("URLSession"),
                       "请求不该由视图发起")

        let actions = codeOnly(try appSource("AppModel+UpdateCheck.swift"))
        XCTAssertTrue(actions.contains("UpdateCheck.evaluate(current:"),
                      "动作层只转调 Core 的判定")
        XCTAssertTrue(actions.contains("AppVersion.shortVersion"),
                      "当前版本在动作层取，视图不传")
        XCTAssertFalse(actions.contains("isNewer"),
                       "版本比较不许在动作层再现一遍")
        XCTAssertFalse(actions.contains("api.github.com"),
                       "动作层也不该出现仓库地址")
    }

    func testReleaseIdentityCarriesNoTrialSuffix() throws {
        let plist = try clientFile("Resources/Packaging/Info.plist")
        XCTAssertFalse(plist.contains("trial"), "Info.plist 里还留着 trial 字样")
        XCTAssertFalse(plist.contains("试用"), "Info.plist 里还留着「试用」字样")

        guard let shortRange = plist.range(of: "<key>CFBundleShortVersionString</key>") else {
            return XCTFail("缺少 CFBundleShortVersionString")
        }
        let after = plist[shortRange.upperBound...]
        guard let valueStart = after.range(of: "<string>"),
              let valueEnd = after.range(of: "</string>") else {
            return XCTFail("CFBundleShortVersionString 没有值")
        }
        let version = String(after[valueStart.upperBound..<valueEnd.lowerBound])
        XCTAssertNotNil(version.range(of: "^\\d+(\\.\\d+){1,2}$", options: .regularExpression),
                        "短版本「\(version)」不是 1.0 / 1.0.0 这种形态")
    }


    func testAppearanceChangesAreBridgedToAppModel() throws {
        let appModel = try appModelCode()
        let publishedLine = appModel.split(separator: "\n").first { line in
            line.contains("@Published") && line.contains("appearanceChoice")
        }
        XCTAssertNil(publishedLine,
                     "appearanceChoice 不该是 AppModel 的 @Published，应转发到 AppearanceController")
    }

    func testAppearancePickerIsTwoWayBoundAndAppliedForReal() throws {
        let settings = codeOnly(try appSource("SettingsView.swift"))
        XCTAssertTrue(settings.contains("model.appearanceChoice"),
                      "外观选择器要绑定到模型")
        XCTAssertFalse(settings.contains("appearanceChoice: .constant"),
                       "外观选择不许用 constant 绑定，点了不改模型")
        XCTAssertTrue(settings.contains("ForEach(AppearanceChoice.allCases)"),
                      "三个选项要由 Core 的 AppearanceChoice 驱动，不能写死在视图里")

        XCTAssertTrue(settings.contains("Picker(\"外观\", selection: appearanceBinding)"),
                      "外观选择器要带「外观」标签，供 LabeledContent 与 VoiceOver 使用")
        XCTAssertTrue(settings.contains(".pickerStyle(.segmented)"),
                      "外观选择器必须是分段样式（参考系统设置），不许用竖排单选组")
        XCTAssertTrue(settings.contains("SettingsLabeledRow(\"外观\")"),
                      "外观行要左标签右选择器一行排布，和系统设置一致")

        let controller = codeOnly(try appSource("AppearanceController.swift"))
        XCTAssertTrue(controller.contains("NSApp.appearance"),
                      "必须真的把外观应用到窗口，只存偏好不算")
        XCTAssertTrue(controller.contains("case .system: return nil"),
                      "「跟随系统」必须是 nil（把决定权交回系统），不是硬套一个浅色")
        XCTAssertTrue(controller.contains("forKey: AppearanceChoice.storageKey"),
                      "偏好 key 只能从 Core 取，不能另写一个字面量")
    }

    func testAppearanceIsAppliedBeforeAnyWindowAppears() throws {
        let code = codeOnly(try appSource("FlashFind2App.swift"))
        guard let launch = braceBlock(after: "func applicationDidFinishLaunching", in: code) else {
            return XCTFail("找不到 applicationDidFinishLaunching")
        }
        guard let applyRange = launch.range(of: "model.applyAppearance()") else {
            return XCTFail("启动路径必须应用上次选的外观")
        }
        guard let presentRange = launch.range(of: "presentOnboardingOrSearch()") else {
            return XCTFail("找不到 presentOnboardingOrSearch")
        }
        XCTAssertLessThan(applyRange.lowerBound, presentRange.lowerBound,
                          "外观要先于任何窗口应用，否则会先闪一下错误外观")
    }

    func testSectionHeadersUseTheSharedTypographyScale() throws {
        let chrome = codeOnly(try appSource("SettingsChrome.swift"))
        guard let card = braceBlock(after: "struct SettingsCard", in: chrome) else {
            return XCTFail("找不到 SettingsCard")
        }
        XCTAssertTrue(card.contains(".ffFont(.settingsSectionHeader)"),
                      "分段标题必须走统一的字体阶梯")

        let core = try clientFile("Sources/FlashFindCore/FlashFindTypography.swift")
        guard let headerStart = core.range(of: "settingsSectionHeader"),
              let headerEnd = core.range(of: "settingsBody",
                                         range: headerStart.upperBound..<core.endIndex) else {
            return XCTFail("Core 侧没有登记 settingsSectionHeader")
        }
        let header = String(core[headerStart.lowerBound..<headerEnd.lowerBound])
        XCTAssertTrue(header.contains("SettingsTypography.sectionHeader"),
                      "分段标题字号必须来自 SettingsTypography，不许另写一个数")
        XCTAssertTrue(header.contains("weight: 0.6"),
                      "分段标题保留半粗字重，与正文拉开层次")

        for file in ["SettingsView.swift"] {
            let source = codeOnly(try appSource(file))
            XCTAssertFalse(source.contains("SettingsTypography.sectionHeader"),
                           "\(file) 里的分段标题要交给 SettingsCard，不要自己排字号")
        }

        let scale = try clientFile("Sources/FlashFindCore/SettingsTypography.swift")
        XCTAssertTrue(scale.contains("sectionHeader"), "Core 侧必须登记 sectionHeader 这一级")
        XCTAssertTrue(scale.contains("pageTitle") && scale.contains("body") && scale.contains("caption"),
                      "字号阶梯要覆盖页面标题 / 正文 / 辅助说明各级")
    }




    func testBuildScriptsFindRepoRootByContentNotByGitOrDepth() throws {
        for name in ["scripts/build_trial.py", "scripts/build_mynas_resources.py"] {
            let script = pythonCode(try clientFile(name))

            XCTAssertFalse(script.contains("parents[2]"),
                           "\(name) 不得按固定目录层级取仓库根：那是内部布局的层级，公开仓里不成立")

            XCTAssertFalse(script.contains("'.git'"),
                           "\(name) 不得把 .git 当作定位仓库根的必要条件：GitHub 的 Download ZIP 解压出来没有 .git")

            for marker in ["Package.swift", "Sources", "MyNASCore"] {
                XCTAssertTrue(script.contains("'\(marker)'") || script.contains("\"\(marker)\""),
                              "\(name) 必须按内容认定仓库根，标记缺 \(marker)")
            }
        }
    }

    private func pythonCode(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false)
            .map { line in
                guard let hash = line.firstIndex(of: "#") else { return String(line) }
                return String(line[line.startIndex..<hash])
            }
            .joined(separator: "\n")
    }


    func testAppLayerReadsModelAndDelegatesClassificationToCore() throws {
        let discovery = codeOnly(try appSource("LocalNetworkDiscovery.swift"))
        XCTAssertTrue(discovery.contains(#"key: "model""#),
                      "要读 _device-info 的 TXT model= 字段，否则拿不到设备型号")
        XCTAssertTrue(discovery.contains("NetworkDiscovery.makeDevices"),
                      "装配与判定必须交给 Core 的 makeDevices，不许在 App 层自己判")
        XCTAssertFalse(discovery.contains("func kind(") || discovery.contains("classify(model")
                       || discovery.contains("DeviceClassifier.classify("),
                       "App 层不该自己实现类型判定")
    }

    func testWizardDefaultsToIdentifiedDevicesAndKeepsShowAll() throws {
        let wizard = codeOnly(try appSource("NASSourceWizardView.swift"))
        XCTAssertTrue(wizard.contains("NetworkDiscovery.shownByDefault"),
                      "默认列表要走 shownByDefault：只有 NAS 与文件服务器出现")
        XCTAssertTrue(wizard.contains("showAllNearbyDevices"),
                      "要有「显示全部」的开关，误判的代价不该由用户承担")
        XCTAssertFalse(wizard.contains("ForEach(discovery.devices)"),
                       "不要把全部局域网设备平铺出来")
    }

    func testDiscoveryDoesNotRewritePortsByServiceType() throws {
        let discovery = codeOnly(try appSource("LocalNetworkDiscovery.swift"))
        let body = try XCTUnwrap(braceBlock(after: "static func preferredPort(", in: discovery),
                                 "preferredPort 必须存在，端口映射只允许写在那里")
        XCTAssertFalse(body.contains("_smb"),
                       "不许再按 _smb 改写端口：Mac 同样广播 _smb，会被连坐")
        XCTAssertFalse(body.contains("5001"),
                       "不许把端口硬写成 5001（那是群晖 DSM 的端口，不是通用的）")
    }

    func testSubnetScanPublishesAsItGoes() throws {
        let discovery = codeOnly(try appSource("LocalNetworkDiscovery.swift"))
        let scan = try XCTUnwrap(braceBlock(after: "func probeOnlineHosts(", in: discovery),
                                 "TCP fallback 探测（probeOnlineHosts）必须存在")
        let loop = try XCTUnwrap(braceBlock(after: "for await hit in group", in: scan),
                                 "收结果的循环必须存在")
        XCTAssertTrue(loop.contains("publish()"),
                      "循环里命中一台就要 publish 一次；只在 finishScan 里发一次，用户要干等 45 秒")
        XCTAssertTrue(loop.contains("probeEvidence"),
                      "发布前要把新命中的那台并进 probeEvidence，否则发了也还是旧列表")
    }

    func testTCPProbeIsAFallbackBehindARP() throws {
        let discovery = codeOnly(try appSource("LocalNetworkDiscovery.swift"))
        let scan = try XCTUnwrap(braceBlock(after: "func probeOnlineHosts(", in: discovery),
                                 "probeOnlineHosts 必须存在")
        XCTAssertTrue(scan.contains("onlineHosts"),
                      "TCP 探测的候选必须来自 ARP 的在线主机，不是整网枚举")
        XCTAssertTrue(scan.contains("subnetHosts"),
                      "拿不到 ARP 表时才退回整网扫描——那时仍要扫，否则发现功能整个没了")
        let pipeline = try XCTUnwrap(braceBlock(after: "func runPipeline(", in: discovery),
                                     "runPipeline 必须存在")
        let arpIndex = try XCTUnwrap(pipeline.range(of: "ARPTableReader.read")?.lowerBound,
                                     "流水线里必须有 ARP 这一步")
        let tcpIndex = try XCTUnwrap(pipeline.range(of: "probeOnlineHosts")?.lowerBound,
                                     "流水线里必须有 TCP fallback")
        XCTAssertTrue(arpIndex < tcpIndex, "ARP 必须排在 TCP 探测前面，否则 fallback 就退化成整网扫")
    }



    func testTheE2ELaunchHookCannotReachReleaseBuilds() throws {
        let hook = try appSource("DebugSupport/E2ELaunchMode.swift")
        XCTAssertTrue(hook.hasPrefix("#if DEBUG"),
                      "整个文件必须包在 `#if DEBUG` 里，否则发布构建里也有这个符号")
        XCTAssertTrue(hook.contains("FF_E2E_LAUNCH"), "启动开关的名字只在这里读")

        let authority = codeOnly(try appSource("MCPAuthority.swift"))
        let marker = try XCTUnwrap(authority.range(of: "FF_AUTHORITY_SOCKET"),
                                   "socket 覆盖不见了；它若被删，6.3b-4 的 E2E 会静默失败")
        XCTAssertTrue(authority[..<marker.lowerBound].contains("#if DEBUG"),
                      "socket 覆盖必须夹在 `#if DEBUG` 里")
    }

    func testStartupDoesNotReadOrMigrateStoredSecrets() throws {
        let model = codeOnly(try appSource("AppModel.swift"))
        let app = codeOnly(try appSource("FlashFind2App.swift"))
        XCTAssertFalse(model.contains("consolidateCredentialsIfNeeded()"))
        XCTAssertFalse(app.contains("CredentialStore.migrate"), "迁移也可能弹授权框，不能放在启动路径")
        XCTAssertTrue(model.contains("autoConnectSavedSources()"), "保留已解锁缓存的后台连接能力")
    }


    func testPasswordFieldHasNoStoredPasswordHintUnderneath() throws {
        let wizard = codeOnly(try appSource("NASSourceWizardView.swift"))
        XCTAssertFalse(wizard.contains("将使用本机保存的密码"),
                       "用户点名删掉这句提示，不许再回来")
        XCTAssertFalse(wizard.contains("keychainHint"),
                       "提示没了，keychainHint 也不该再被视图引用")
        XCTAssertTrue(wizard.contains("PlainSecureField(text: $model.nativeNASPassword"),
                      "密码框本身必须还在")
    }



    func testWizardTakesCredentialsFromTheCorePicker() throws {
        let controller = codeOnly(try appSource("NASSourceWizardController.swift"))
        XCTAssertTrue(controller.contains("NASCredentialPick.pick("),
                      "取值必须走 Core 的 NASCredentialPick，两条路共用一个出口")
        XCTAssertFalse(controller.contains("PendingCredential(password: saved, otp: nil)"),
                       "钥匙串那条路不许把动态码写死成 nil —— 那就是死循环的根因")
        XCTAssertTrue(controller.contains("PendingCredential(password: picked.password, otp: picked.otp)"),
                      "账密那条路必须把 Core 给出的动态码原样带上")
    }


    func testSpacePreviewDoesNotWaitForAPreselectedRow() throws {
        let view = codeOnly(try appSource("SearchView.swift"))
        let start = try XCTUnwrap(view.range(of: "SearchKeyboardScope(enabled: true"),
                                  "搜索浮窗必须挂键盘作用域")
        let tail = String(view[start.lowerBound...])
        let end = try XCTUnwrap(tail.range(of: ".frame(width: 0, height: 0)"),
                                "作用域后面应紧跟零尺寸修饰符，取不到就说明切片点失配")
        let scope = String(tail[tail.startIndex..<end.lowerBound])

        let argument = try XCTUnwrap(
            scope.split(separator: "\n").first(where: { $0.contains("hasSelectableResult:") }),
            "必须显式传 hasSelectableResult")
        XCTAssertFalse(argument.contains("selectedResult"),
                       "不能用「已经选中」当判据：第一次按 ↓ 时它必为 nil，导航不会激活。实际：\(argument)")
        XCTAssertTrue(argument.contains("results.isEmpty"),
                      "要按「有没有可选条目」判定。实际：\(argument)")
    }

    func testTypingAndClickingReleaseTheSpaceKeyBackToTextInput() throws {
        let scope = codeOnly(try appSource("SearchKeyboardScope.swift"))
        XCTAssertTrue(scope.contains("if event.type == .leftMouseDown"),
                      "左键点击必须单独处理")
        XCTAssertTrue(scope.contains("self.navigation.reset()"),
                      "点击结果行后要交还空格：否则焦点回到输入框时空格仍被吞")
        XCTAssertTrue(scope.contains("navigation.record(route, hasResult: self.hasSelectableResult)"),
                      "导航记录必须用同一份 hasSelectableResult")
        XCTAssertTrue(scope.contains("c.navigation.reset()"),
                      "query 变化（用户继续打字）时必须复位导航")
    }

    func testPreviewPanelClosesOnSpaceItself() throws {
        let code = codeOnly(try appSource("QuickLookPreview.swift"))
        XCTAssertTrue(code.contains("func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool"),
                      "预览面板必须实现 handle 事件代理方法")
        XCTAssertTrue(code.contains("event.keyCode == 49"),
                      "要认的是空格（keyCode 49）")
        XCTAssertTrue(code.contains("panel.orderOut(nil)"),
                      "空格要关闭面板")
        XCTAssertTrue(code.contains("if panel.isVisible, sameItem"),
                      "同一个文件再按一次应当关闭（要先判 isVisible + sameItem），而不是重新弹一次")
    }

    func testInteractiveCredentialReadBringsPreferencesWindowForward() throws {
        let app = codeOnly(try appSource("FlashFind2App.swift"))
        XCTAssertTrue(app.contains("CredentialStore.onInteractiveRead = {"),
                      "没人订阅交互式读凭据 —— 钥匙串框关掉后设置窗口会沉到别的 App 后面")
        XCTAssertTrue(app.contains("bringPreferencesForwardAfterSystemPrompt()"),
                      "订阅了却没把窗口提回前台")

        let restore = codeOnly(try appSource("WindowRestore.swift"))
        let forward = try body(of: "bringPreferencesForwardAfterSystemPrompt", in: restore)
        let calls = forward.components(separatedBy: "raisePresentedPreferencesWindow()").count - 1
        XCTAssertEqual(calls, 2,
                       "要提两次：框关掉系统才把激活还给对方，只提一次会被重新压上来（实际 \(calls) 次）")

        let raise = try body(of: "raisePresentedPreferencesWindow", in: restore)
        XCTAssertTrue(raise.contains("NSApp.activate"),
                      "提窗口前必须先激活应用：非激活态下 makeKeyAndOrderFront 不生效")
        XCTAssertTrue(raise.contains("restorePresentedPreferencesWindow("),
                      "激活之后还得把窗口排到最前")
    }

    private func body(of name: String, in source: String) throws -> String {
        var signature: Range<String.Index>?
        for anchor in ["func \(name)(", "var \(name):", "var \(name) "] {
            if let found = source.range(of: anchor) { signature = found; break }
        }
        guard let signature else {
            XCTFail("App 层找不到 func/var \(name)，名字改了要同步改这条断言")
            return ""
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
        XCTFail("func \(name) 的花括号没有配平")
        return ""
    }


    func testLocationOrderStillComesFromTheSavedSettings() throws {
        let code = try appModelCode()
        let items = try body(of: "commandItems", in: code)
        XCTAssertTrue(items.contains("SearchCommandArrangement.arrange("),
                      "候选顺序必须走 Core 的重排，不能只按目录自然顺序")
        XCTAssertTrue(items.contains("quickPick.order(for: kind)"),
                      "顺序要取用户设置；取错了侧边栏的顺序就是白存")
        XCTAssertTrue(items.contains("hidden: quickPick.hiddenIDs(for: kind)"),
                      "★ 用户当年删掉的候选必须在这一层滤掉：过滤器一删，它们会全部回到侧边栏")

        for gone in ["func quickPickRows(", "func canResetQuickPick(", "func moveQuickPick(",
                     "func deleteQuickPick(", "func replaceQuickPick(", "func quickPickReplacements(",
                     "func resetQuickPick(", "func applyQuickPick("] {
            XCTAssertFalse(code.contains(gone),
                           "\(gone) 的入口已经删掉：设置页不再有位置顺序这一栏")
        }

        let settings = codeOnly(try appSource("SettingsView.swift"))
        let searchForm = try body(of: "searchForm", in: settings)
        XCTAssertFalse(searchForm.contains("QuickPickSettingsSection("),
                       "「搜索工具 ▸ 命令快捷键」整张卡片必须删掉")
        XCTAssertFalse(searchForm.contains("命令快捷键"),
                       "卡片里的那一行也不许留")
    }

    func testPreviewWizardDraftHookIsPreviewOnly() throws {
        let controller = codeOnly(try appSource("NASSourceWizardController.swift"))
        let hook = try body(of: "loadPreviewWizardDraftIfRequested", in: controller)
        XCTAssertTrue(hook.contains("guard AppEnvironment.isPreview"),
                      "★ 预览钩子第一句就必须是「只在预览包里」")
        XCTAssertTrue(hook.contains("FF_UI_WIZARD"),
                      "钩子变量名改成别的，截图脚本与文档就对不上了")
        XCTAssertFalse(hook.contains("nasSources"),
                       "★ 预览钩子不许碰真实来源列表")
    }

    func testWizardOffersBulkScopeSelectionThroughCore() throws {
        let view = codeOnly(try appSource("NASSourceWizardView.swift"))
        let section = try body(of: "sharesSection", in: view)

        XCTAssertTrue(section.contains("trailing: {"),
                      "全选 / 取消全选要挂在标题行右侧，不是列表里的一行")
        for label in ["\"全选\"", "\"取消全选\""] {
            XCTAssertTrue(section.contains(label), "搜索位置顶部缺了 \(label) 按钮")
        }
        XCTAssertTrue(section.contains("model.selectAllDraftScopes()"), "全选没有接到模型上")
        XCTAssertTrue(section.contains("model.clearAllDraftScopes()"), "取消全选没有接到模型上")
        XCTAssertTrue(section.contains("model.offersBulkDraftScopeSelection"),
                      "位置只有一个时不该出现这两颗按钮，这个判断要由 Core 出")
        XCTAssertTrue(section.contains("model.canSelectAllDraftScopes"),
                      "「全选」可不可点要由 Core 判")
        XCTAssertTrue(section.contains("model.canClearAllDraftScopes"),
                      "「取消全选」可不可点要由 Core 判")
        XCTAssertFalse(section.contains("Set("),
                       "★ 界面里出现集合运算，说明判定被搬回了 App 层")

        let controller = codeOnly(try appSource("NASSourceWizardController.swift"))
        let selectAll = try body(of: "selectAllDraftScopes", in: controller)
        XCTAssertTrue(selectAll.contains("ScopeBulkSelection.selectAll(available: draftAvailableShares)"),
                      "全选的集合必须由 Core 的 ScopeBulkSelection 算")
        let clearAll = try body(of: "clearAllDraftScopes", in: controller)
        XCTAssertTrue(clearAll.contains("ScopeBulkSelection.clearAll()"),
                      "取消全选也要走 Core，不许在控制器里写死空数组")
        for bulk in [selectAll, clearAll] {
            XCTAssertTrue(bulk.contains("applyDraftScopes("),
                          "批量入口必须走与单点勾选同一条提交管线")
            XCTAssertFalse(bulk.contains("draftSource.scopes ="),
                           "★ 批量入口不许自己写集合：绕开 applyDraftScopes 就等于绕开串行化")
        }
        XCTAssertTrue(controller.contains("private func applyDraftScopes("),
                      "三处入口共用的提交管线必须只有一个")

        let offered = try body(of: "offersBulkDraftScopeSelection", in: controller)
        XCTAssertTrue(offered.contains("ScopeBulkSelection.isOffered(available: draftAvailableShares)"),
                      "是否提供批量入口要由 Core 判")
        let canSelect = try body(of: "canSelectAllDraftScopes", in: controller)
        XCTAssertTrue(canSelect.contains("ScopeBulkSelection.canSelectAll(") ,
                      "「全选」的可用性要由 Core 判")
        let canClear = try body(of: "canClearAllDraftScopes", in: controller)
        XCTAssertTrue(canClear.contains("ScopeBulkSelection.canClearAll("),
                      "「取消全选」的可用性要由 Core 判")
    }

    func testSourceDetailAllowsRenamingWithoutReconnecting() throws {
        let view = codeOnly(try appSource("SettingsView.swift"))
        let detail = try body(of: "identity", in: view)

        XCTAssertTrue(detail.contains("SettingsLabeledRow(\"名称\")"),
                      "来源详情里没有「名称」行：连上以后仍然没地方改名")
        XCTAssertTrue(detail.contains("source-detail-name"),
                      "名称输入框要有稳定的无障碍标识，否则真机点验与 AX 脚本都定位不到")
        XCTAssertTrue(detail.contains(".textFieldStyle(.roundedBorder)"),
                      "★ 名称必须是可输入的 TextField，不是只读的 Text")
        XCTAssertTrue(detail.contains("model.renameSource("),
                      "名称没有接到模型上，打字不会落盘")
        XCTAssertTrue(detail.contains("model.nasSources.first(where:"),
                      "★ 绑定必须在 get 里现取模型：闭包捕获的 `source` 是本次求值的值拷贝，"
                      + "写入后要等整页重算才更新，中间那一帧会把用户刚敲的字符盖回去")

        let controller = codeOnly(try appSource("NASSourceWizardController.swift"))
        let rename = try body(of: "renameSource", in: controller)
        XCTAssertTrue(rename.contains("NASSourceRename.isRename("),
                      "要不要写盘、要不要同步 Provider，得由 Core 的规则判")
        XCTAssertTrue(rename.contains("NASSourceRename.normalized("),
                      "名字的规范化（换行折空格）必须走 Core，不许在控制器里自己拼")
        XCTAssertTrue(rename.contains("persistSources()"),
                      "改完名字要落盘，否则重启就回去了")
        XCTAssertTrue(rename.contains("updateDisplayName("),
                      "已连接的那台必须立刻换名字，否则结果行的来源徽标还是旧名")
        for forbidden in ["rebuildNativeProviders()", "invalidate()", "changedQuery()"] {
            XCTAssertFalse(rename.contains(forbidden),
                           "★ renameSource 里出现 \(forbidden)：改名会掉线或清空当前结果。"
                           + "名字不参与连接身份（sourceID 由 id 派生），没有任何理由动它们")
        }
    }

    func testSearchBatchMergeGoesThroughCoreAndAssignsOnce() throws {
        let code = codeOnly(try appSource("AppModel+Search.swift"))
        XCTAssertTrue(code.contains("integrateResults(event.results)"),
                      "结果批必须走 `integrateResults`（上限、去重、总数、一次赋值都在 Core 的窗口里）")
        XCTAssertTrue(code.contains("resultWindow.integrate(incoming)"),
                      "★ `integrateResults` 必须真的调 Core 的 `SearchResultWindow.integrate`，"
                      + "不许在这里再拼一遍排序")
        let window = codeOnly(try coreSource("SearchResultLimit.swift"))
        XCTAssertTrue(window.contains("SearchResultMerge.apply(existing: all, incoming: incoming)"),
                      "★ 窗口内部必须复用 `SearchResultMerge`：排两套顺序会让「合并 == 一次排完」这条不变量失效")
        XCTAssertFalse(code.contains("results.append("),
                       "★ 事件闭包里逐条 append：每行一次 objectWillChange，结果上千条时界面开始卡")
        XCTAssertFalse(code.contains("results.sort"),
                       "★ 排序规则只许有一份：闭包里再 sort 一次，就等于放弃了 Core 的 tie-break")
        XCTAssertFalse(code.contains(".prefix(200)"),
                       "★ 200 只许出现在 `SearchResultLimit.perSearch` 一处，界面与模型都不许再写一遍")
    }

    func testSettingsPaneSwitchReplacesContentAndScrollsToTop() throws {
        let settings = codeOnly(try appSource("SettingsView.swift"))

        XCTAssertTrue(settings.contains(".id(pane)"),
                      "★ 内容没有 `.id(pane)`：切页时 SwiftUI 会把新旧两页按位置插值（内容漂移）")
        XCTAssertTrue(settings.contains("ScrollViewReader"),
                      "切页回顶需要 `ScrollViewReader`：缺了它只能继承上一页的滚动偏移")
        XCTAssertTrue(settings.contains("proxy.scrollTo(SettingsLayout.topAnchor"),
                      "★ 切页必须 `scrollTo` 回顶，否则从滚到一半的长页切到短页就是「漂移」")

        XCTAssertTrue(settings.contains("transaction.animation = nil"),
                      "回顶要用无动画事务，否则会与 0.16s 的淡入叠成「边滑边淡」")

        for name in ["generalForm", "searchForm", "aiForm", "advancedForm"] {
            let block = try XCTUnwrap(braceBlock(after: "var \(name)", in: settings),
                                      "取不到 \(name) 的块，本条断言失去意义")
            XCTAssertTrue(block.contains("VStack(alignment: .leading, spacing: 22)"),
                          "\(name) 的根容器与其它三页不一致（间距/对齐会各偏一点）")
        }

        XCTAssertTrue(settings.contains("SettingsOverlayScrollers()"),
                      "★ 设置页的 ScrollView 必须挂 `SettingsOverlayScrollers`："
                      + "否则「内容超一屏的页」比别的页窄 15pt、整体左移 7.5pt")
        let chrome = codeOnly(try appSource("SettingsChrome.swift"))
        XCTAssertTrue(chrome.contains("scrollerStyle = .overlay"),
                      "★ 滚动条必须改成 overlay（不占宽度）；改成 legacy 就会让长页内容整体左移")
        XCTAssertTrue(chrome.contains("view.window?.contentView"),
                      "★ 要从窗口根视图找 NSScrollView：`.background` 挂上去的视图是它的兄弟，"
                      + "`enclosingScrollView` 会拿到 nil（第一版就是这么没生效的）")
        XCTAssertFalse(settings.contains(".scrollIndicators(.hidden)"),
                       "不许用「隐藏指示器」糊过去：那是把「还能往下滚」的唯一提示也删了")
    }


    func testResultsPanelObserversDeclareMainThreadIsolation() throws {
        let panel = codeOnly(try appSource("SearchResultsPanel.swift"))
        let observe = try XCTUnwrap(braceBlock(after: "private func observe()", in: panel),
                                    "取不到 observe() 的函数体，本条断言失去意义")
        let observers = observe.components(separatedBy: "addObserver(forName:").count - 1
        let declared = observe.components(separatedBy: "MainActor.assumeIsolated").count - 1
        XCTAssertEqual(observers, 4, "结果窗的通知观察者应当只有 4 个（新增时要一并确认隔离）")
        XCTAssertEqual(declared, observers,
                       "每个通知闭包都要 `MainActor.assumeIsolated`；"
                       + "别换成 `Task { @MainActor in }` —— 多跳一拍会让 `isPlacing` 读到复位后的值")
    }

    func testSearchFieldHomeRecordsAnyPointerDragIncludingWhileLifted() throws {
        let controller = codeOnly(try appSource("SearchPanelController.swift"))
        let remember = try XCTUnwrap(braceBlock(after: "private func rememberHome()", in: controller),
                                     "取不到 rememberHome() 的函数体，本条断言失去意义")
        XCTAssertTrue(remember.contains("PointerButton.isDown"),
                      "记 home 的唯一判据是「鼠标按着」：\(remember)")
        XCTAssertFalse(remember.contains("autoPlaced"),
                       "★ 一旦把 `autoPlaced: fieldLift > 0` 加回来，「抬起之后的人手拖动」就又被吞掉")
        XCTAssertTrue(remember.contains("fieldLift = 0"),
                      "★ 用户接管位置后要清掉本轮抬升账，否则 restoreHome() 会按旧 home 把他拖到的位置拉回去")
    }

    func testConnectedLabelRequiresAnApplicationRoundTrip() throws {
        let reachability = codeOnly(try coreSource("DeviceReachability.swift"))
        XCTAssertTrue(reachability.contains("func evidence(statusCode:"),
                      "Core 必须把「有没有拿到 HTTP 响应行」作为证据判据")
        XCTAssertTrue(reachability.contains("func display(ready:"),
                      "Core 必须有唯一的展示判据，别在视图里另拼一套")

        let row = codeOnly(try coreSource("NASSourceRowModel.swift"))
        XCTAssertTrue(row.contains("DeviceReachability.display("),
                      "★ 来源行必须问 Core 的在线判据，不能只凭 ready 就写「已连接」")
        XCTAssertTrue(row.contains("DeviceReachability.offlineDetail"),
                      "设备不可达时要有明确文案，且只有一个出处")

        let diagnostics = codeOnly(try coreSource("ConnectionDiagnostics.swift"))
        XCTAssertTrue(diagnostics.contains("DeviceReachability"),
                      "诊断摘要的「连接」一行也必须带在线证据，不能只报会话状态")

        guard let rawProbe = try? appSource("DevicePresenceProbe.swift") else {
            XCTFail("缺少按需探活执行器 DevicePresenceProbe.swift")
            return
        }
        let probe = codeOnly(rawProbe)
        XCTAssertTrue(probe.contains("URLSession"), "★ 必须走应用层往返，不能用裸 socket")
        XCTAssertTrue(probe.contains("data(for:"), "★ 判据是收到 HTTP 响应，不是 connect 成功")
        XCTAssertTrue(probe.contains("serverTrust") || probe.contains("didReceive challenge"),
                      "★ 必须允许自签证书，否则在线设备会被 TLS 失败误判离线")
        XCTAssertFalse(probe.contains("SMBReachabilityProbe"),
                       "★ 445 探活是打开文件用的，不许拿来判来源在线")
        for forbidden in ["markReadyOnCurrentCore(false)", "resetCoreSource", "disconnectOne("] {
            XCTAssertFalse(probe.contains(forbidden),
                           "★ 探活失败只改显示，不许清登录会话：\(forbidden)")
        }

        let actions = codeOnly(try appSource("AppModel+Sources.swift"))
        XCTAssertTrue(actions.contains("deviceEvidence"),
                      "sourceRow 必须把探活证据交给 Core 行模型")
        XCTAssertTrue(actions.contains("probeDevicePresence"),
                      "运行连接诊断时要顺带验一次设备在不在线")

        let settings = codeOnly(try appSource("SettingsView.swift"))
        XCTAssertTrue(settings.contains("probeDevicePresence()"),
                      "★ 打开设置页要按需触发一次探活，否则「已连接」仍是没验过的粘性标志")

        let controller = codeOnly(try appSource("SearchPanelController.swift"))
        XCTAssertTrue(controller.contains("probeDevicePresence()"),
                      "唤起搜索窗时也要按需验一次，侧边栏副标题才不会骗人")
    }

    func testUnpinnedWindowsFormAnAppKitWindowGroupAndPinnedWindowStaysIndependent() throws {
        let controller = codeOnly(try appSource("SearchPanelController.swift"))
        XCTAssertTrue(controller.contains("WindowGroupPolicy."),
                      "★ 挂/解绑判据必须在 Core；App 层不许另写一套")
        XCTAssertTrue(controller.contains("addChildWindow("),
                      "★ 未固定时结果窗要挂成搜索框的 child window")
        XCTAssertTrue(controller.contains("removeChildWindow("),
                      "★ 结果窗隐藏 / 整组收起时要解绑")
        XCTAssertFalse(controller.contains("isSyncing"),
                      "★ 父子组生效后不许再留 didMove 追赶与跨帧同步标志")

        let results = codeOnly(try appSource("SearchResultsPanel.swift"))
        XCTAssertFalse(results.contains("performDrag(with:"),
                       "★ 1.1.69：跨窗口转发整条删掉 —— 真机证明它挡不住结果窗被单独拖走")
        XCTAssertTrue(results.contains("WindowGroupPolicy.mayDragResultsWindowIndependently"),
                      "★ 结果窗的拖动能力由 Core 判据决定")
        XCTAssertFalse(results.contains("isMovableByWindowBackground = true"),
                       "★ 未固定结果窗不许单独拖动，只能跟搜索框整体走")

        let pinned = codeOnly(try appSource("PinnedResultsWindow.swift"))
        XCTAssertTrue(pinned.contains("WindowGroupPolicy.mayDragResultsWindowIndependently"),
                      "★ 钉住后的快照窗保持独立可任意拖，不受联动影响")
    }
}
