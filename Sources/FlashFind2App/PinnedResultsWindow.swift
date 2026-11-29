import AppKit
import SwiftUI
import FlashFindCore

/// 「钉在桌面上」的那一批搜索结果长什么样。
///
/// 用户 2026-10-28：搜索结果默认在搜索框下方，**可以拖到任意位置并钉在桌面上**，
/// 保留这一次的结果；随后搜索框可以继续搜下一组，下一组也能钉。
///
/// ## 2026-10-28 追加：钉住之后筛选还在
///
/// 用户：「钉住以后保留文件类型和文件位置的筛选」。于是这一块**照旧有**
/// 顶部类型条与左侧位置侧边栏，初始选中项就是钉住那一刻的限定。
/// 改了之后在**这一批结果里**就地重筛（`SearchResultFilter`），不重新搜索——
/// 钉住的意义就是「这一批不变」，重新搜一次等于把它变成另一个东西。
///
/// ★ 题头因此不再写位置名：位置在这一块里是可改的，题头那句话会当场变成谎话。
struct PinnedResultsView: View {
    let snapshot: PinnedResults
    @ObservedObject var model: AppModel
    /// 这块窗口的高度：**开窗时定死**，之后不再变。
    ///
    /// ★★ 2026-10-28 报障：「现在选择钉住搜索结果的区域位置会随机的跳一下」。
    ///   原来高度由「筛完还剩几行」算，而 SwiftUI 是在窗口**已经显示之后**
    ///   才把新高度同步给窗口的（`SearchPanelSizing` 挪上沿），于是第一帧的
    ///   高度只要与开窗时算的不一致（筛掉了几行、或首帧还没布局完），
    ///   窗口就会在眼前挪一下。现在高度算一次、传进来，窗口再也不动。
    ///   筛完行数变少时底下留白，「筛到空」也不会把窗口缩成一条。
    let height: CGFloat
    let close: () -> Void

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    /// 指针停在哪一行。钉住的窗口里没有键盘导航，悬停就是唯一的高亮来源。
    @State private var hoveredID: SearchResult.ID?
    /// 这一块里此刻的类型 / 位置限定（初值 = 钉住那一刻的限定）。
    @State private var fileType: SearchFileTypeCatalog.FileType?
    @State private var location: SearchTarget

    init(snapshot: PinnedResults, model: AppModel, height: CGFloat, close: @escaping () -> Void) {
        self.snapshot = snapshot
        self.model = model
        self.height = height
        self.close = close
        _fileType = State(initialValue: snapshot.fileType)
        _location = State(initialValue: snapshot.location)
    }

    private var style: SearchGlassStyle {
        SearchGlass.style(reduceTransparency: reduceTransparency)
    }

    /// 筛完之后真正显示的行。
    private var rows: [SearchResult] { snapshot.rows(fileType: fileType, location: location) }

    private var sidebarEntries: [SearchSidebar.Entry] { model.sidebarEntries }
    private var sidebarSelectionID: String? {
        SearchSidebar.selectedID(for: location, in: sidebarEntries)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            SearchResultsToolbar(fileType: fileType,
                                 selectType: selectType,
                                 style: style,
                                 canPin: false,
                                 pin: nil)
            HStack(spacing: 0) {
                SearchResultsSidebar(entries: sidebarEntries,
                                     selectedID: sidebarSelectionID,
                                     style: style,
                                     select: selectSidebarEntry(at:))
                Rectangle()
                    .fill(Color(nsColor: .separatorColor).opacity(0.55))
                    .frame(width: SearchModuleLayout.sidebarDividerWidth)
                    .frame(maxHeight: .infinity)
                    .accessibilityHidden(true)
                list
            }
        }
        .frame(width: SearchModuleLayout.pinnedWidth, height: height)
        .searchModuleSurface(style)
        // ★ 这里**故意**没有 `SearchPanelSizing`：窗口高度在开窗时已经定死，
        //   再让 SwiftUI 同步一次就是那个「钉住后跳一下」的来源（见 `height` 的注释）。
        .accessibilityElement(children: .contain)
        .accessibilityLabel("钉住的搜索结果：\(snapshot.title)，\(snapshot.countText(matching: rows.count))")
    }

    // MARK: - 筛选

    /// 点类型条某一段（换算仍在 Core 的 `SearchTypeBar`，视图不认 id 的字面值）。
    private func selectType(_ id: String) {
        let next = SearchTypeBar.fileType(for: id)
        guard next != fileType else { return }
        fileType = next
    }

    /// 点侧边栏第几行。
    private func selectSidebarEntry(at index: Int) {
        guard sidebarEntries.indices.contains(index) else { return }
        let next = sidebarEntries[index].target
        guard next != location else { return }
        location = next
    }

    // MARK: - 题头与列表

    /// 题头：既是信息行，也是这个窗口唯一的拖动把手。
    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "pin.fill")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(snapshot.title)
                .ffFont(.pinnedTitle)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            Text(snapshot.countText(matching: rows.count))
                .ffFont(.pinnedCount).monospacedDigit()
                .foregroundStyle(.secondary)
                .fixedSize()
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("关闭（⌘W）")
            .accessibilityLabel("关闭")
        }
        .padding(.leading, SearchModuleLayout.fieldInset)
        .padding(.trailing, SearchModuleLayout.fieldInset - 8)
        .frame(height: SearchModuleLayout.pinnedHeaderHeight)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color(nsColor: .separatorColor).opacity(0.45))
                .frame(height: 0.5)
        }
    }

    @ViewBuilder private var list: some View {
        if rows.isEmpty {
            // 筛到空要说清是「这一批里筛没了」，不是「没搜到过」。
            // 高度固定之后这里要**自己居中**：窗口不再跟着行数缩，文字若还贴着顶，
            // 底下就是一大片空玻璃，看起来像没画完。
            Text("这一批结果里没有符合当前筛选的文件")
                .ffFont(.pinnedEmpty)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.vertical, SearchModuleLayout.pinnedListPadding)
        } else {
            // 同一次渲染共用一个 now，理由同结果模块（避免同屏时间漂移）。
            let rowNow = Date()
            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(rows) { result in
                        row(result, now: rowNow)
                    }
                }
                .padding(.vertical, SearchModuleLayout.pinnedListPadding)
            }
            .scrollIndicators(.automatic)
        }
    }

    private func row(_ result: SearchResult, now: Date) -> some View {
        SearchResultRow(result: result,
                        isSelected: false,
                        style: style,
                        isHovered: hoveredID == result.id,
                        ageText: ResultAgeText.relative(modified: result.modifiedDate, now: now))
            .background {
                // 玻璃模式下 `SearchResultRow` 自己不画底色（结果模块里由滑动遮罩负责），
                // 而钉住的窗口里没有遮罩，所以悬停高亮由这里补一层很浅的底。
                if hoveredID == result.id, style == .glass {
                    RoundedRectangle(cornerRadius: SearchModuleLayout.rowLensRadius, style: .continuous)
                        .fill(.primary.opacity(0.06))
                        .padding(.horizontal, SearchModuleLayout.rowLensInset)
                        .padding(.vertical, 2)
                }
            }
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { hoveredID = result.id }
                else if hoveredID == result.id { hoveredID = nil }
            }
            .onTapGesture(count: 2) { model.openPinned(result) }
            .contextMenu { ResultContextMenu(result: result, pinned: true, model: model) }
    }
}

/// 管理所有「钉住的搜索结果」窗口。
///
/// 每次点「钉住」新建一块，互不影响：用户可以连着钉三批、并排比对。
///
/// ★ 为什么用 `NSPanel` + `.floating`：用户要「钉在桌面上」——
///   切到别的 App 之后这批结果还得看得见（这正是钉住与「留在这里」的区别）。
///   `canJoinAllSpaces` 让它在切 Space 时也跟着，否则「钉住」只在当前桌面成立。
@MainActor
final class PinnedResultsWindows {
    static let shared = PinnedResultsWindows()

    private var panels: [UUID: NSPanel] = [:]
    /// 打开的先后顺序：新窗口按这个顺序错开摆放，不叠成一摞。
    private var order: [UUID] = []
    private weak var model: AppModel?
    private var keyMonitor: Any?

    /// 钉住一批结果。返回是否真的开了一块（空列表不会开）。
    ///
    /// `anchor` = **搜索框那一块**的 frame（拿不到时回落成 key window）。
    func present(_ snapshot: PinnedResults, model: AppModel, near anchor: NSRect?) -> Bool {
        guard !snapshot.isEmpty, panels[snapshot.id] == nil else { return false }
        self.model = model
        // ★★ 高度按**快照本身的行数**算，不按「钉住那一刻筛完剩几行」。
        //   2026-10-30 报障（用户：钉住后「结果变小、还显示搜索不到」）：
        //   原来的写法传的是筛后行数，而 `.local` 判据有 bug 把整批筛成 0 行，
        //   `windowHeight` 里的 `max(visible, 1)` 就把窗口开成**一行高**——
        //   于是「筛选判错」被放大成「窗口塌了」。就算判据是对的，用户钉住时
        //   恰好筛到 1 行（或筛到空）也会得到一条玻璃缝。
        //   快照的行数才是「这一批有多少东西」；筛只是临时的探索，
        //   筛少了底下留白、筛空了居中写一句话，窗口都不该变形。
        //
        // ★★ 这只是**理想高度**：还要按屏幕上的实际空间收行，见下面的 `PinnedWindowPlacement`。
        let intrinsic = snapshot.windowHeight(rowCount: snapshot.rows.count,
                                              rowHeight: SearchLayout.rowHeight)
        // 每多一块就错开一点：钉第二块时它不会正好盖住第一块。
        // ★ 错开量必须**计入可用空间**（plan 里做的）：它会把窗口往下推，推出去再夹回来
        //   就又压住搜索框了——那正是 2026-11-01 那半个题头的成因之一。
        let offset = CGFloat(order.count % 6) * 26
        let visible = anchor.flatMap { anchor in
            (NSScreen.screens.first { $0.visibleFrame.intersects(anchor) } ?? NSScreen.main)?.visibleFrame
        } ?? NSScreen.main?.visibleFrame
        // ★★ 摆位交给 Core（可测）。规矩只剩一条：**先看空间，再定高度**，
        //   放不下就按整行收，而不是把窗口顶上去盖住搜索框。
        //   2026-11-01 报障（用户）：「钉住的时候应该是搜索的数量变多了，导致钉住的
        //   内容钻到搜索框下方了」——条数一多窗口就高，旧代码只剩「顶回屏幕内」这一条
        //   退路，于是上沿正好压在搜索框上，题头与类型条整块看不见。
        var size: NSSize
        var origin: NSPoint
        if let anchor, let visible {
            let plan = PinnedWindowPlacement.plan(field: anchor,
                                                  intrinsicHeight: intrinsic,
                                                  rowHeight: SearchLayout.rowHeight,
                                                  offset: offset,
                                                  screen: visible)
            size = NSSize(width: SearchModuleLayout.pinnedWidth, height: plan.height)
            origin = NSPoint(x: anchor.minX + offset, y: plan.originY)
        } else if let visible {
            // 拿不到搜索框：按屏幕居中摆（**不要**按 key window —— 那可能是结果窗或上一块钉住窗，
            // 同一批结果从不同窗口钉出去落点就不同，用户看到的是「随机跳」）。
            let height = min(intrinsic, visible.height - PinnedWindowPlacement.margin * 2)
            size = NSSize(width: SearchModuleLayout.pinnedWidth, height: height)
            origin = NSPoint(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2)
        } else {
            size = NSSize(width: SearchModuleLayout.pinnedWidth, height: intrinsic)
            origin = .zero
        }
        // ★ 只夹横向：纵向由 plan 保证（它已经把高度收到放得下）。
        //   旧代码在这里对 y 也夹了一次，那一步会把「放不下」悄悄变成「压住搜索框」。
        //   ★ 要把真实 y 一起传进去：选屏靠的是整块矩形（见 `clampedX` 的注释）。
        origin.x = clampedX(origin.x, y: origin.y, size: size)
        let panel = makePanel(for: snapshot, model: model, height: size.height)
        // ★★ 位置与尺寸**一次摆齐**，而且在 `orderFront` 之前：
        //   先上屏再挪就是用户看到的「跳一下」。高度已经定死，
        //   视图侧不再有 `SearchPanelSizing`，所以上屏之后不会再被改一次。
        panel.setFrame(NSRect(origin: origin, size: size), display: false)
        // 让 SwiftUI 把第一帧布局跑完（`defer: false` 的窗口此刻还没有内容）：
        // 布局若在上屏后才发生，macOS 会按内容的固有尺寸再调一次窗口。
        panel.contentView?.layoutSubtreeIfNeeded()
        panels[snapshot.id] = panel
        order.append(snapshot.id)
        installKeyMonitorIfNeeded()
        NSApplication.shared.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        return true
    }

    func close(_ id: UUID) {
        guard let panel = panels.removeValue(forKey: id) else { return }
        order.removeAll { $0 == id }
        panel.orderOut(nil)
        panel.close()
        if panels.isEmpty { removeKeyMonitor() }
    }

    func closeAll() {
        for id in order { close(id) }
    }

    /// 当前开着几块（预览与核对用）。
    var count: Int { panels.count }

    /// 最上面（最后打开）那块钉住窗的 frame —— 导览要高亮它。
    var topMostFrame: NSRect? { order.last.flatMap { panels[$0]?.frame } }

    /// 把刚开的那块钉住窗摆到指定位置（尺寸保持它自己的）。
    ///
    /// 钉住要的结果是「这一批结果从搜索框下方挪到桌面上」——落点就是**结果窗刚才在的地方**。
    /// 让 `PinnedWindowPlacement` 从锚点推一次也可以，但推出来的落点会因行数、错开量、
    /// 屏幕空间而变化；直接用结果窗的 frame 最符合直觉，也不会与搜索框打架
    /// （2026-11-30 用户：「钉住的位置还是不对」）。
    func placeNewest(at frame: NSRect) {
        guard let id = order.last, let panel = panels[id] else { return }
        var target = frame
        target.size = panel.frame.size
        panel.setFrame(target, display: true)
    }


    #if DEBUG
    /// 仅预览：把已钉住的窗挪到**搜索框上方**。
    ///
    /// 演示「钉住一批、再搜一批」时，搜索框下方被新的结果模块占着——这正对应
    /// `present` 摆位规矩的第 2 条「下方放不下就摆上方」，只是这里的「放不下」
    /// 由演示脚本安排。生产构建编译掉，不影响真实摆位。
    func demoMovePanelsAboveField() {
        guard AppEnvironment.isPreview,
              let anchor = SearchWindowRegistry.shared.fieldFrame else { return }
        for panel in panels.values {
            let frame = NSRect(x: anchor.minX,
                               y: anchor.maxY + SearchModuleLayout.moduleGap,
                               width: panel.frame.width, height: panel.frame.height)
            panel.setFrame(frame, display: true)
        }
    }
    #endif

    private func makePanel(for snapshot: PinnedResults, model: AppModel, height: CGFloat) -> NSPanel {
        let panel = PinnedResultsPanel(contentRect: NSRect(x: 0, y: 0,
                                                           width: SearchModuleLayout.pinnedWidth,
                                                           height: height),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // 与搜索浮窗同一条：窗口自己没有表面，玻璃由视图里那块模块画。
        // 透明窗的阴影按**窗口矩形**算，会把圆角外填成一整块方影，所以关掉。
        panel.hasShadow = false
        panel.level = .floating
        // ★★ 2026-10-30 报障（用户）：「闪寻的钉住还是伪钉住，我想要的钉住是始终显示在
        //   屏幕的上层」。`NSPanel.hidesOnDeactivate` **默认是 true** —— 一旦你点别的
        //   App，钉住的窗口跟着整个 App 一起隐起来，等回到闪寻才重新出现。
        //   这跟「钉在桌面上」正好是反的：钉住的定义就是**不属于前台也要看得见**。
        //   两块搜索浮窗早就设成 false 了，只有这里漏了（钉住比搜索窗晚出世一天）。
        panel.hidesOnDeactivate = false
        // ★★ 用户契约（2026-11-08 22:19）：「只有固定以后才能拖动，否则就是整体移动」。
        //   这一块是**钉住后的快照窗**，正是唯一允许按住背景任意拖的结果窗；
        //   判据与未固定的结果窗共用 Core 一处，避免契约分叉。
        panel.isMovableByWindowBackground =
            WindowGroupPolicy.mayDragResultsWindowIndependently(isPinnedSnapshot: true)
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.appearance = AppEnvironment.previewAppearance
        panel.title = snapshot.title
        let root = PinnedResultsView(snapshot: snapshot, model: model, height: height) { [weak self] in
            self?.close(snapshot.id)
        }
        let host = NSHostingView(rootView: root)
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = host
        return panel
    }

    /// 横向夹一下，别把窗口钉到屏幕外面去。
    ///
    /// ★ 纵向**不在这里夹**：纵向由 `PinnedWindowPlacement` 负责（它先收高度再定位）。
    ///   2026-11-01 之前这里连 y 一起夹，于是「下方放不下」被这一步悄悄改成
    ///   「往上顶、压住搜索框」，用户看到的是钉住窗的题头整块不见。
    ///
    /// ★★ 选屏必须拿**完整的窗口矩形**（真实 x / y / 宽 / 高）。第一版写成只传 x、
    ///   y 硬写 `0`：那条 `y: 0` 落在**主屏**底边，副屏与主屏纵向错开（副屏在上/下）
    ///   时永远不相交 ⇒ 回落到 `NSScreen.main`，于是副屏上的钉住窗被横向夹回主屏。
    ///   单屏下两种写法结果相同，所以只能靠「形状」守住，不能靠真机偶然发现。
    private func clampedX(_ x: CGFloat, y: CGFloat, size: NSSize) -> CGFloat {
        let probe = NSRect(x: x, y: y, width: size.width, height: size.height)
        let screen = NSScreen.screens.first { $0.visibleFrame.intersects(probe) } ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { return x }
        return min(max(x, frame.minX + 12), frame.maxX - size.width - 12)
    }

    /// ⌘W 关掉**当前这块**钉住的窗口。
    ///
    /// ★ 为什么不用菜单项 / `performClose:`：这是无标题栏的 `NSPanel`，
    ///   没有关闭按钮，`performClose` 对它就是一声系统提示音。
    ///   监视器只看「key window 是不是我们开的」，别的窗口（设置、搜索框）一概不碰。
    private func installKeyMonitorIfNeeded() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self else { return event }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard flags == .command,
                  event.charactersIgnoringModifiers?.lowercased() == "w",
                  let window = event.window,
                  let id = self.panels.first(where: { $0.value === window })?.key else { return event }
            self.close(id)
            return nil
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }
}

/// 无标题栏的结果窗口：能成为 key（否则 ⌘W 收不到），但不出现在窗口菜单里。
private final class PinnedResultsPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}
