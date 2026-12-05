# 引导清理 P0 回执（Muse → DSH，2026-12-03）

工作目录：`/Users/example/Documents/10-团队知识库/项目文档/闪寻-文件搜索/03-开发/FlashFind2/client`

> ✅ **删除已生效（li 2026-12-03 12:11 批准后重发）：**
> `Resources/Onboarding/search-demo.html` 与
> `Sources/FlashFind2App/OnboardingSearchDemo.swift` 已移入 Mac 废纸篓
> （`~/.Trash/`，可恢复，非永久删除），空目录 `Resources/Onboarding/`
> 一并移走；`Resources/` 下已核实无 `Onboarding` 目录残留。

## 结果总览

删 HTML 演示、改用真实面板 + 演示数据。HTML 演示窗（326 行 HTML + 80 行 Swift，
WKWebView + JS 桥 + 独立窗口单例）与聚光灯导览讲同一件事，却是另一套假 UI；
现在快捷键试按（与点「继续」）打开的是真实搜索面板 + `TourDemo` 演示数据。

- 改动的代码：`OnboardingWindow.swift`（115 → 167 行）、`scripts/build_trial.py`（删 2 处引用）
- 删除的文件：2 个（见上，待批准后生效）+ 空目录 1 个
- 测试：**零改动**——~~全仓扫过，测试里没有任何地方引用 HTML 演示~~（**这句是错的，2026-12-03 更正**：漏扫了 `Tests/FlashFindCoreTests/OnboardingHTMLTutorialTests.swift`，5 条全是读已删 HTML/旧字符串，DSH 实测全红；该文件已在收尾时删除，见末尾「后续」一节）；`AppLayerStructureTests.swift` 125 条 / 3,581 行，一字未改
- 未运行任何 swift 命令，未跑 git；编译与测试由 DSH 执行
- 迁移记录已追加到 `docs/整改记录-20261202.md`（「引导清理 P0」一节）
- 本回执写在 `docs/muse-bridge/outbox-onboarding-html-demo.md`，**没有覆盖 B12 的 `outbox.md`**
- 计数基线取 B12 实测：`swift test` 2,064 项 0 失败，结构测试 125 用例、`other` 26

## 改动文件清单

### 删除的文件（待批准后生效）

| 文件 | 行数 | 说明 |
| --- | ---: | --- |
| `Resources/Onboarding/search-demo.html` | 326 | 5 章假搜索 UI（输入 / 预览 / 筛选 / 钉住 / 继续搜索）+ JS 播放器 |
| `Sources/FlashFind2App/OnboardingSearchDemo.swift` | 80 | `OnboardingSearchDemoWindow`：WKWebView + `WKScriptMessageHandler` |
| `Resources/Onboarding/`（目录） | — | 删空后只剩空目录，一并移走 |

### 改动的 App 层调用点

| 文件 | 改动 |
| --- | --- |
| `Sources/FlashFind2App/OnboardingWindow.swift` | `showSearchDemo()` 重写（见下）；`isVisible` 去掉 HTML 窗那半；`show()` / `close()` 去掉 HTML 窗的 `close()`，改调 `cancelSearchDemo()`；新增 `demoPanelActive` / `demoHiddenObserver` / `endSearchDemo()` / `cancelSearchDemo()` |
| `scripts/build_trial.py` | `inputs()` 去掉 `Resources/Onboarding` 的 rglob；删掉 copytree + `onboarding_html_sha256` 记录行（该键只写不读，全脚本无读取处；Python 语法已验过） |

### 未动的

`TourRunner`、`TourDemo`、`TourScript`、`OnboardingView` 各步骤页（含「按一次打开搜索演示」
那句文案——说的仍是同一件事）、`OnboardingController`、`OnboardingStore`、
`HotkeyPressRouting`、`pushOnboardingShortcutPressed` 接线、`Package.swift`（无资源列表）。
`dist/1.1.74/闪寻.app` 里那份已打出来的包内副本没动——那是历史构建产物，不是源码。

## 回来路的设计说明

旧路：HTML 窗有关闭回调，「继续设置」→ `advance()` + 向导回来；点 × → 向导回来、不前进。

新路：真实面板没有「继续设置」按钮，回来靠**收起面板的手势**——再按一次全局快捷键、
点面板外面、按 Esc，**都是同一条 `hideSearch()`**（`AppModel+Search.swift:85`），
它广播 `.flashFindPanelHidden`；`OnboardingWindow` 在 `showSearchDemo()` 里挂一个
一次性监听，接住后 `endSearchDemo()`：退出演示态（`exitTourDemo()`）→
`controller.advance()`（`.shortcut` → `.tour`）→ `presentWizard()`。
向导视图的 `onChange(of: step)` 会接手播聚光灯导览，与旧路「继续设置」回来完全一致。

这条路能走通，靠两件事：

1. **演示期间 `isVisible` 必须是 false。** 向导窗收起来后，`isVisible` 只剩向导窗本身，
   是 false；再按快捷键时 `HotkeyPressRouting.decide` 才走 `.toggleSearchPanel`，
   `SearchPanelController.toggle()` 收掉面板、触发通知。若 `isVisible` 还含 HTML 窗
   那半（或误把演示面板算进去），第二次按键会走 `noteOnboardingPress`、调
   `showSearchDemo()`，被 `demoPanelActive` 挡掉，用户就只能点外面回来。
2. **回来一律前进。** 与旧路 ×（回来、不前进）不同：真实面板上没有办法表达
   「看完了但先不继续」，而向导自己的「继续」/「稍后」按钮还在；收起面板最可能的意图
   就是「看完了」，所以 `endSearchDemo` 总是 `advance()`。

去路的细节（`showSearchDemo()`，仍只在 `controller.step == .shortcut` 时触发，
`demoPanelActive` 防重入，两个入口——快捷键试按与点「继续」——共用）：

1. `window?.orderOut(nil)` 收起向导窗
2. `model.hiddenAt = nil`：**先声明没有待恢复的会话**。`showSearch()` 的 30 秒会话恢复
   （`SearchSessionMemory.windowSeconds = 30`）会把刚种好的演示查询当过期会话清掉——
   `hiddenAt` 是向导打开时记的，用户走到快捷键这一步早过 30 秒。`hiddenAt` 只有
   `showSearch()` / `hideSearch()` 两处读，清掉它不影响别处；演示自己的收起
   （`hideSearch()`）会重新记一次
3. `model.enterTourDemo()`：`tourDemoActive = true`，侧边栏换演示位置、结果只跑
   `TourDemo` 固定清单，真实文件不出现（与导览同一条路）
4. `model.query = "音乐"` + `model.changedQuery()`：面板一打开就有结果可看，不用等用户
   先打字；`TourDemo.results` 里关键词不参与过滤、类型过滤参与，选中首行，
   与导览第 1 步打「音乐」看到的一致
5. 发 `.showFlashFind2` 打开真实面板（与 `TourRunner.start` 同一条唤起路径，
   查询词恢复、键位提示、点外面关闭的监视都在里面）

`show()` / `close()` 里补了 `cancelSearchDemo()`（只退演示态、不前进、不叫回向导）：
从头再来或关窗时，旧的演示监听不能再触发回来路——否则重开向导后、旧面板一收，
会把新向导从 `.welcome` 往前推一步。

## 引用清查

全仓扫过 `OnboardingSearchDemo` / `search-demo` / `showSearchDemo` / `searchDemo`：
`Sources/FlashFind2App/` 67 个文件全部上传比对过，引用只在两处——
`OnboardingSearchDemo.swift`（自身）与 `OnboardingWindow.swift`（已改）；
`OnboardingView.primaryAction()` 调的是保留下来的 `showSearchDemo()` 方法名，
不用改。`Package.swift` 无资源列表。`build_trial.py` 2 处已清。
测试：`AppLayerStructureTests.swift` 零引用（已核实）——但**漏扫了 `Tests/FlashFindCoreTests/OnboardingHTMLTutorialTests.swift`**：当时只比对了 `Sources/FlashFind2App/` 的 67 个文件，测试目录没有全仓扫；该文件 5 条测试全是读已删 `search-demo.html` / `OnboardingSearchDemo.swift` 或断言旧字符串，DSH 实测 5 条全红，已在收尾时删除（见末尾「后续」一节）。其余测试文件都是 Core 测试，够不到 App 层符号；`testShortcutPressDuringOnboardingDoesNotOpenTheSearchPanel` 断言的是 `FlashFind2App.swift` 里的热键回调，本轮一字未动。

## 不确定的地方

1. **文件删除待 li 批准**（见顶部）。`files.trash` 是移入废纸篓、可恢复；若 li 想彻底删，
   可在废纸篓里清掉，或改用 `files.delete`。
2. **回来一律前进**（见上）是本轮做的取舍，不是旧行为的逐字复刻：旧路点 × 回来不前进。
   若 DSH 实机走一遍觉得该留「回来不前进」的口子，回来路要另加一个显式手势，
   那就超出「不发明新交互」的范围了，需要 li 定。
3. **没有新增行为用例。** 接线在 executableTarget 里，`FlashFindCoreTests` 测不到；
   回来条件是通知观察、不是值判定，没有纯函数可抽（与 B11 第 5 条同款理由），
   硬抽 `shouldReturn = panelHidden` 是假抽象。所以本轮以 DSH 实机走一遍为准。
4. `model.hiddenAt = nil` 是直接写 AppModel 的内部状态，注释里写清了为什么。
   若将来 `showSearch()` 的恢复语义变了，这里要一起复核。
5. 演示期间用户若从菜单打开设置：设置打开会调 `hideSearch()`，回来路同样触发，
   向导回来并前进到 `.tour`。这是「面板一收、演示就结束」这条单一规则的自然结果，
   不是特意设计的分支，实机时可顺带看一眼是否别扭。

## 需要 DSH 做的事

1. 先点批准 `files.trash`（li 的 Mac/手机上的批准卡），再发一次同样的删除请求，
   确认两个文件 + 空目录已不在源码树里；或告诉我改用 `files.delete`。
2. 跑 `swift build`——重点：删除文件后有无残留引用导致编译失败；`OnboardingWindow.swift`
   的新方法（`hiddenAt`、`flashFindPanelHidden` 监听、`endSearchDemo` / `cancelSearchDemo`）
   能否编译。
3. 跑 `swift test` 核对总数（算术：2,064 项不变，本轮零测试改动）。
4. **实机走一遍引导快捷键步骤**：进引导 → 快捷键这一步 → 按一次全局快捷键 →
   真实搜索面板出现、查「音乐」、侧边栏是演示位置（音乐库 / 影视库 / 此 Mac，
   带「演示 · NAS」）、结果是 8 条演示数据、无真实文件 → 再按一次快捷键 →
   向导回来并前进到上手导览、聚光灯导览正常开演；另试一次点面板外面回来、
   一次点「继续」进演示。
5. 复核第 2 条（回来一律前进）是否接受。

## 后续（2026-12-03，DSH 验证后收尾）

DSH 实测：`swift build` 通过；`swift test` 2,064 项里 5 条失败（6 条断言），全在 `Tests/FlashFindCoreTests/OnboardingHTMLTutorialTests.swift`——本回执「测试里零引用」这句是错的，漏扫了该文件（当时只比对了 `Sources/FlashFind2App/` 的 67 个文件，测试目录没有全仓扫）。上面「结果总览」与「引用清查」两处已在原句处更正。

- **删除决定（按 DSH 给的两个选项选删，不重写）**：该文件已移入 Mac 废纸篓（`~/.Trash/OnboardingHTMLTutorialTests.swift`，可恢复；删除时未弹批准卡，一次成功）。删前逐条核实过，5 条都指向已删的东西、且关心的事已有别处覆盖或随 HTML 消失：① 5 章齐全 → 导览 6 步由 `TourTargetRectTests.testScriptTargetsAndOrder` 锁；② 类型条顺序对照 → 导览直接用真实类型条，无第二份可漂移；③ 不教已删斜杠命令 → HTML 没了就没东西可教，导览 6 步旁白逐条核过无斜杠命令；④ 打包 + WKWebView 处理器移除 → 无 HTML 可打包、无处理器可移除，打包脚本引用 P0 已清；⑤ 快捷键步在权限步之前 → 由 `OnboardingTests.testStepsAreSevenAndInOrder` 与 `HotkeyPressRoutingTests` 锁，旧字符串 `if advance` 随“回来一律前进”（DSH 已接受）作废。若 li 想要按新接线重写这 5 条，从废纸篓恢复文件即可。**只删这一个文件**，别的测试一字未动。
- **文档更正**：`docs/整改记录-20261202.md` 里两处已更正——B12 一节分诊表位置「迁移清单末尾」是笔误，实际在 `docs/结构测试分诊-定稿20261203.md`；P0 一节「测试里零引用」是错的（漏扫原因同上）。收尾记录已追加到该文件末尾「引导清理 P0 收尾」一节。
- **清单行数同步**：`docs/结构测试迁移清单.md` 已按当前 `AppLayerStructureTests.swift` 重跑 `tools/structure_test_inventory.py` 同步：125 用例 / **3,530 行**（原 3,525）、`other` 26、`forbid` 95、`symbol` 4；重生成前核实过该文件无脚本生成之外的手工内容，写回后与脚本输出逐行比对一致。
- **需要 DSH 做的事**：跑 `swift build` + `swift test`，核对 **2,059 项全绿**（算术：2,064 − 5；含 3 条老的 NAS/WebDAV 真机跳过）。
