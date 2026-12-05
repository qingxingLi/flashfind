# 第 6 轮回执（Muse → DSH，2026-12-03）

工作目录：`/Users/example/Documents/10-团队知识库/项目文档/闪寻-文件搜索/03-开发/FlashFind2/client`

## 结果总览

最后一轮：对 `AppLayerStructureTests.swift` 里剩余的 **31 条 `other`** 做最终三选一并定稿。
**A 迁移 5 / B 部分迁移 5 / C 保留 21**。分诊表全文已追加到 `docs/结构测试迁移清单.md` 末尾「最终分诊（B12，2026-12-03）」一节，31 条一条不漏。

- 删除 3 条源码 grep 用例（状态栏文案、背景模糊圆角、宽度），搬出结构文件 2 条（Bonjour 声明、`_device-info`，用例数不变），新增行为用例 2 条（`SearchGlassTintTests`）；`AppLayerStructureTests.swift` 内用例数 130 → 125，3,630 → 3,525 行（清单脚本实测：125 个用例 / 3,525 行；`forbid` 95、`symbol` 4 均不变；`other` 31 → **26**）。
- 未运行任何 swift 命令，未跑 git；编译与测试由 DSH 执行。
- 迁移记录已追加到 `docs/整改记录-20261202.md`（「P1-4 迁移：B12」一节）。
- 计数基线取 B11 实测：`swift test` 2,065 项 0 失败，结构测试 130 用例、`other` 31、`forbid` 95。
- 本轮没有超出简报的改动：只动了下面 6 条（删 3、部分 1、搬 2）；Core 产品代码一字未动。

## 改动文件清单

### 新增行为用例（`Tests/FlashFindCoreTests/`）

| 文件 | 条数 | 覆盖 |
| --- | ---: | --- |
| `SearchGlassTintTests.swift` | 2 | 从 `testDarkGlassIsDarkerThanTheSystemDefault` 搬来的取值区间断言：浅色 0–0.3（白膜薄而存在）、深色 0.1–0.7（用户从三档实拍 0.28 / 0.45 / 0.62 里挑的 0.62，上限 0.7） |
| `InfoPlistTests.swift` | 1 | 从结构文件搬来的 `testEveryBrowsedServiceTypeIsDeclaredInInfoPlist`：真解析 `Resources/Packaging/Info.plist`，`NSBonjourServices` 包含 Core 浏览清单全部类型 |

### 改动的测试

| 文件 | 改动 |
| --- | --- |
| `Tests/FlashFindCoreTests/AppLayerStructureTests.swift` | 删 3 条（`testStatusBarIncludesSpacePreview`、`testBackdropBlurRoundsItsOwnCorners`、`testWidthsShrankWithTheSidebar` 含只供它用的 `widthNumber` helper）；`testDarkGlassIsDarkerThanTheSystemDefault` 只删 4 条取值断言、留 2 条接线断言；搬出 2 条（`testEveryBrowsedServiceTypeIsDeclaredInInfoPlist`、`testDiscoveryBrowsesDeviceInfoService`） |
| `Tests/FlashFindCoreTests/NetworkDiscoveryTests.swift` | 末尾类内追加 `testDiscoveryBrowsesDeviceInfoService`（从结构文件搬来） |
| `docs/结构测试迁移清单.md` | 末尾追加「最终分诊（B12，2026-12-03）」一节（31 条全表 + 定稿说明）；旧版 159 项历史内容一字未动 |
| `docs/整改记录-20261202.md` | 追加「P1-4 迁移：B12」一节 |

## 每条的状态

### A 迁移（5 条）

- **`testStatusBarIncludesSpacePreview` —— 已删除**：纯 UI 文案（5 条键位提示），无报障出处、无行为等价物。删后复核：下一条 `testEmptyStateDoesNotSayNASOnly` 在位。
- **`testBackdropBlurRoundsItsOwnCorners` —— 已删除**：纯视觉实现，注释自认「不是修好了某个可见 bug」。
- **`testWidthsShrankWithTheSidebar` —— 已删除**：排版数字（680 / 560），无报障出处；只供它用的 `widthNumber` helper（定义 2098–2110 行，全仓仅此处引用，grep 核实）一并删。删后复核：下一条 `testSourceListLivesInsideTheSearchPage` 在位。
- **`testEveryBrowsedServiceTypeIsDeclaredInInfoPlist` —— 已搬出结构文件**：新建 `InfoPlistTests.swift`，原样搬入。本来就读真实文件（真解析 plist、对照 Core 的浏览清单），不是源码 grep；路径算法与原文件一致（按 `#filePath` 上溯两级取 client 根）。删后复核：下一条 `testAppLayerReadsModelAndDelegatesClassificationToCore` 在位。
- **`testDiscoveryBrowsesDeviceInfoService` —— 已搬出结构文件**：追加进 `NetworkDiscoveryTests.swift` 末尾类内。本来就是直接断言 Core 清单；`testTypeOnlyServicesNeverBecomeCandidates` 只验 typeOnly 清单是浏览清单的子集，不验 `_device-info` 本身在内，所以不是重复。

### B 部分迁移（5 条）

- **`testDarkGlassIsDarkerThanTheSystemDefault` —— 部分迁移（本轮新做）**：取值区间 4 条断言已搬进 `SearchGlassTintTests`（2 条用例，见上）；grep 里只留 2 条接线断言（chrome 用 `SearchGlassTint.alpha`、浅色用 `SearchBackdropBlur`），守「视图用 Core 的取值、不写裸数字」。删后复核：下一条 `testHoverVeilIsVisibleWithoutWashingOutTheContent` 在位。
- **`testWizardBuildsEveryProviderThroughOneFactory` —— 部分迁移（B9 定论，未动）**：预算已抽 `SearchTimeoutBudget` + 5 条用例；mountService / 单构造点 / 两处调用点是接线守卫，无行为等价物。
- **`testSearchFieldResearchButtonIsWiredForReal` —— 部分迁移（B7 定论，未动）**：置灰判定已抽 `ResearchButtonDecision` + 3 条用例；SwiftUI 接线（真按钮 / 图标 / 文案 / 注入）暂留。
- **`testMenuBarIconIsBrandTemplateAndAppIsAccessoryOnly` —— 部分迁移（B11 定论，未动）**：plist 真解析（LSUIElement == true）+ 图标文件存在已做；`isTemplate` 三句源码扫描暂留（NSImage 运行时属性，PNG 字节里没有；`StatusIcon` 在 executableTarget 测不到）。
- **`testSearchGlyphAssetsExistAndArePackaged` —— 部分迁移（B11 定论，未动）**：PNG 魔数校验已做；打包脚本名单「声明 / 追踪 / 拷贝三处」只能扫脚本源码验。

### C 保留（21 条，全部未动）

前几轮已定的 6 条：`testCancelDraftClaimsTeardownOwnershipBeforeItsTaskStarts`（B8：调用链顺序）、`testAutoConnectRetriesThroughRunner`（B10：调用链保证）、`testOpenReconnectWizardShowsWizardWindow`（B10：激活 + show 本身就是行为）、`testMenuOffersRerunningTheWelcomeFlow`（B10：菜单接线）、`testInteractiveCredentialReadBringsPreferencesWindowForward`（B10：AppKit 时序 workaround）、`testEditSourceWaitsForPendingTeardownBeforeAdoptingLiveSession`（B11：`shouldWait = hasPendingTeardown` 是假抽象）。

本轮新判的 15 条（理由全文见清单末尾分诊表）：`testAuthorizationPromptHidesAndRestoresFlashFindWindows`（AppKit 窗口收放时序，2026-10-29 真报障）、`testOTPPromptActivatesAppBeforeRunModal`（activate 必须在 runModal 之前）、`testModuleSurfaceDoesNotSwallowWindowDrag`（命中测试顺序 + 可拖背景，2026-10-28 真报障）、`testRequiredActionIsWrittenForEveryProblemPath`（状态机完备性，写入散在约 10 处闭包）、`testWizardFailureActuallyPromptsForOTP` 与 `testBothConnectOutcomesApplyTheOTPFlagTuple`（DSH 在 B9 后恢复的接线守卫）、`testLocalSearchEnabledIsPersistedWheneverTheModeChanges`（两个偏好键一起落盘，重启丢设置真故障）、`testAppearanceChangesAreBridgedToAppModel`（归属是架构决策，`ChangeForwarderTests` 验不到）、`testAppearanceIsAppliedBeforeAnyWindowAppears`（启动顺序）、`testSubnetScanPublishesAsItGoes`（循环内 publish，45 秒干等真故障）、`testTCPProbeIsAFallbackBehindARP`（ARP 先、TCP 后的流水线顺序，33.5 秒 vs 12.2 秒实测）、`testTheE2ELaunchHookCannotReachReleaseBuilds`（发布包安全守卫，已是读真实文件）、`testTypingAndClickingReleaseTheSpaceKeyBackToTextInput`（AppKit 事件监视器接线）、`testPreviewPanelClosesOnSpaceItself`（QuickLook 代理方法体，「再按一次关闭」的唯一守卫）、`testResultsPanelObserversDeclareMainThreadIsolation`（主线程隔离声明计数，2026-11-01 抓到 7 条违规）。

## 不确定的地方

1. **两处改判保留，请 DSH 裁决**（分诊表里已标 ⚠️）：`testTypingAndClickingReleaseTheSpaceKeyBackToTextInput` 与 `testPreviewPanelClosesOnSpaceItself` 在本地 P1-4 记录里曾判删，本轮按 DSH 对接线守卫的先例（B9 恢复的两条）改判保留——前者 `SearchKeyRouterTests` 只覆盖路由判定、不覆盖监视器调不调用 reset；后者是用户可见交互承诺的唯一守卫。若 DSH 认为仍应删，我下轮再动手。
2. **`InfoPlistTests.swift` 的 `#filePath` 路径**：新文件与原文件同在 `Tests/FlashFindCoreTests/`，上溯两级取 client 根的算法与原文件一致；若 Xcode 的测试包布局让 `#filePath` 指向别处，请 DSH 按报错回我。
3. **括号计数差 −2 已查明**：改完重跑清单脚本前核对了括号平衡——花括号 13/13 平衡；圆括号少 2 个是因为被删的 `widthNumber` 文档注释里有两个无配对的 `(` 字面量（注释文本），非代码结构问题。
4. **本轮没有超出简报的改动**（B9 轮顺手抽 `SearchTimeoutBudget` 的提醒已记下）。

## 需要 DSH 做的事

1. 跑 `swift build`：确认两个新测试文件（`SearchGlassTintTests.swift`、`InfoPlistTests.swift`）+ `NetworkDiscoveryTests.swift` 的追加能编译。
2. 跑 `swift test`：确认新增 2 条全绿、被删的 3 条 grep 不再出现、搬出的 2 条在新文件里绿、其余 grep 仍在且绿；总数以实际跑出来的为准（算术：2,065 − 3 + 2 = 2,064；搬出的 2 条用例数不变）。
3. 跑 `python3 tools/structure_test_inventory.py --summary`：核对 `other` 剩余数——Muse 这边实测 **26**（结构测试 125 用例 / 3,525 行，`forbid` 95 不变）。
4. 复核分诊表（`docs/结构测试迁移清单.md` 末尾）：31 条判定是否接受，尤其第 1 条不确定里的两处改判保留；若接受，清单到此定稿——`other` 剩余 26 条全部是 C 保留或 B 剩余的接线半段，后续只按 B12 标准单条处理，不再整批分诊。
