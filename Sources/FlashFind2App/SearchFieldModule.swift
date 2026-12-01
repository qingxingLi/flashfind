import SwiftUI
import FlashFindCore

/// **搜索框模块**（文件边界 = 模块边界）。
///
/// 2026-10-27 用户要求把搜索窗拆成模块：搜索框一块、搜索结果一块，中间留一道空白；
/// 代码上也分开成文件，以后单改某一块不会牵动另一块。
///
/// 这一块自己就是**完整的玻璃面**（圆角由 `SearchModuleLayout.moduleRadius` 给）。
/// 以前它是一整块大玻璃里的第一行，还在里面又套了一枚胶囊，于是只有搜索框时
/// 外面裹着一层壳、胶囊四周多出遮罩——这次全部去掉。
///
/// ## 这一块里只剩输入行（2026-10-28）
///
/// 曾经它住着两行：输入行 + **文件类型条**。用户同一天又改了主意——
/// 「把文件类型和搜索结果模块放在一起，搜索结果顶部文件类型」——
/// 类型条于是搬到 `SearchResultsToolbar`（结果模块顶部那条）。
/// 这里只留输入行与首屏那次性的键位提示。
///
/// ★ 输入行开头那排蓝色限定标签在 2026-10-27 晚被删掉（用户：「蓝色标签是
///   `\` / `/` 输入的命令相关的功能？可以删除」）。限定的**状态**没变
///   （仍由 `SearchTokenBar` 持有），只是不再在输入行里画出来。
struct SearchFieldModule: View {
    @Binding var query: String
    let focused: FocusState<Bool>.Binding
    let searching: Bool
    let submit: () -> Void
    /// 用当前关键词**重跑一次**全部来源。
    ///
    /// 触发场景很具体：某台 NAS 偶发报
    /// 「设备返回的分页数据不完整（IncompleteResponse）」时，用户自己发现
    /// 「再搜一次就好了」——那就该有一个一键重来的入口，而不是逼他删掉关键词
    /// 重新敲一遍（删空会让 `changedQuery` 提前返回，反而更麻烦）。
    let research: () -> Void
    /// 点品牌图标 = 打开设置（用户 2026-10-27：「闪寻图标设计成可以点击的」）。
    let openSettings: () -> Void
    /// 首屏那次性的键位提示（只在没有关键词时出现，几秒后自己消失）。
    let showsHint: Bool
    let hintLines: [String]
    let hintHeight: CGFloat
    /// 表面：玻璃（macOS 26+）或材质（15 及以下）。整块模块共用一套。
    let style: SearchGlassStyle

    /// 最近搜索（空 = 没有历史，那一枚历史按钮就不出现 —— 新装用户看不到它）。
    ///
    /// ★ 为什么是弹层而不是「空输入时把结果区换成历史列表」：
    ///   结果模块在关键词为空时**故意不出现**（`SearchModuleLayout.showsContentModule`，
    ///   那条规则是为了消除侧边栏频繁跳动，不能为了历史去动它）。弹层不改变
    ///   任何窗口高度，也就不碰这条已经调好的规则。
    let history: [String]
    let applyHistory: (String) -> Void
    let removeHistory: (String) -> Void
    let clearHistory: () -> Void

    @State private var showsHistory = false

    /// 这一块的总高：输入行（+ 首屏提示）。
    ///
    /// ★ 与 `SearchView.fieldModuleHeight` 必须同式：那一边算窗口高度、
    /// 这一边约束自己，差一个常量就多出一条空白或被裁掉一截。
    static func height(showsHint: Bool, hintHeight: CGFloat) -> CGFloat {
        SearchLayout.searchHeight + (showsHint ? hintHeight : 0)
    }

    var body: some View {
        VStack(spacing: 0) {
            row
            if showsHint {
                HStack(spacing: 14) {
                    ForEach(hintLines, id: \.self) { line in
                        Text(line).ffFont(.fieldHint).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, SearchModuleLayout.fieldInset)
                .frame(height: hintHeight)
                .accessibilityIdentifier("search-hint-guide")
            }
        }
        // 整块模块就是一块玻璃面；圆角来自 Core，两个模块必须同值。
        .searchModuleSurface(style)
        .frame(height: Self.height(showsHint: showsHint, hintHeight: hintHeight))
    }

    /// 最近搜索弹层。点一条 = 填回输入框并重搜；右侧 × 只删这一条。
    private var historyPopover: some View {
        HistoryPopoverContent(history: history,
                              applyHistory: { text in
                                  applyHistory(text)
                                  showsHistory = false
                              },
                              removeHistory: removeHistory,
                              clearHistory: {
                                  clearHistory()
                                  showsHistory = false
                              })
    }

    /// 输入行本体（不带任何背景：背景由模块给）。
    private var row: some View {
        HStack(spacing: 14) {
            // 搜索框前导图标用**自家品牌字形**（圆环 + 闪电），不用系统放大镜。
            // 模板图跟随明暗自动着色，外层的 `.secondary` 负责把它压到与系统搜索框同档的灰度。
            // 22pt 那套素材是专为这个高度画的（Retina 要 44px，状态栏素材只有 36px）。
            //
            // ★ 它是一个**按钮**（用户 2026-10-27：「闪寻图标设计成可以点击的，
            //   点击后进入设置界面」）。所以不能再标 `accessibilityHidden`：
            //   装饰性图标对读屏隐藏，入口按钮必须能读出来。
            Button(action: openSettings) {
                Image(nsImage: StatusIcon.searchFieldGlyph())
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("打开设置")
            .accessibilityLabel("打开设置")
            // 占位文案 = 品牌名（用户 2026-10-29：「搜索文件与文件夹换成品牌名『闪寻』」）。
            // 读屏标签仍写全「搜索文件与文件夹」—— 读屏用户听到「闪寻」不知道这框是干嘛的，
            // 而视觉上占位文案只有两个汉字的位置，写全称会挤。
            TextField("闪寻", text: $query)
                .textFieldStyle(.plain).ffFont(.searchField)
                .focused(focused).onSubmit(submit)
                .accessibilityLabel("搜索文件与文件夹")
            if searching { ProgressView().controlSize(.small).accessibilityLabel("正在搜索") }
            if !query.isEmpty {
                Button { query = ""; focused.wrappedValue = true } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).help("清除搜索").accessibilityLabel("清除搜索")
            }
            if !history.isEmpty {
                Button { showsHistory.toggle() } label: {
                    Image(systemName: "clock.arrow.circlepath").font(.system(size: 15))
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .help("最近搜索").accessibilityLabel("最近搜索")
                .accessibilityIdentifier("search-history-button")
                .popover(isPresented: $showsHistory, arrowEdge: .bottom) { historyPopover }
            }
            // 重新搜索放在最右侧。
            // 图标而非文字，是为了不挤占关键词输入框的宽度；名字走 help 与读屏。
            Button(action: research) {
                Image(systemName: "arrow.clockwise").font(.system(size: 17))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(.secondary)
            // 关键词为空时重搜没有意义（changedQuery 会直接清空返回），
            // 所以置灰，别给一个点了没反应的按钮。
            .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .help("重新搜索").accessibilityLabel("重新搜索")
        }
        .padding(.horizontal, SearchModuleLayout.fieldInset)
        .frame(height: SearchLayout.searchHeight)
    }
}


/// 最近搜索弹层的内容。
///
/// ★ 尺寸**写死**（宽 300、行高 26、最多 8 行再滚动）。
///   之前是没有固定高度的 `VStack` + 最多 20 行：popover 弹出时会先按内容量一次
///   尺寸、再逐帧展开，高度不定那几帧就在反复重排 —— 那正是"打开动画掉帧"的来源。
///   现在无论有几条历史，弹出的尺寸都一次到位。
///
/// ★ 逐行不再挂 `.help`：每个 tooltip 都要装一个 tracking area，20 行就是 40 个，
///   而 popover 弹出那一瞬间正是它们在装（改成整块一条提示 + 行内无障碍标签）。
private struct HistoryPopoverContent: View {
    let history: [String]
    let applyHistory: (String) -> Void
    let removeHistory: (String) -> Void
    let clearHistory: () -> Void

    private static let rowHeight: CGFloat = 26
    private static let maxVisibleRows = 8

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text("最近搜索").ffFont(.settingsBody)
                Spacer(minLength: 0)
                Button("清空", action: clearHistory)
                    .buttonStyle(.plain)
                    .ffFont(.settingsCaption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("search-history-clear")
            }
            .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 6)

            Divider()

            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(history, id: \.self) { text in
                        historyRow(text)
                    }
                }
            }
            .frame(height: CGFloat(max(1, min(history.count, Self.maxVisibleRows))) * Self.rowHeight)
            .help("点一条重新搜索，× 删掉它")
        }
        .frame(width: 300)
        .accessibilityIdentifier("search-history-popover")
    }

    private func historyRow(_ text: String) -> some View {
        HStack(spacing: 6) {
            Button { applyHistory(text) } label: {
                Text(text).ffFont(.settingsBody)
                    .lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("用「\(text)」重新搜索")
            Button { removeHistory(text) } label: {
                Image(systemName: "xmark").font(.system(size: 9, weight: .semibold))
                    .frame(width: 18, height: 18).contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(.tertiary)
            .accessibilityLabel("删除「\(text)」")
        }
        .padding(.horizontal, 12)
        .frame(height: Self.rowHeight)
    }
}
