import AppKit
import SwiftUI
import FlashFindCore

/// 搜索结果那一块窗口的**页面**。
///
/// ## 为什么它现在是独立窗口（2026-10-28）
///
/// 用户：「钉住前后的搜索框和搜索结果都应该可以单独移动」。同一个窗口里的两块
/// 只能一起动，所以结果那一块搬出来单独一窗。拆开之后：
/// * 2026-10-28 起的旧规则是「拖动互不影响（完全不跟）」；
/// * ★★ 2026-11-08 用户改了主意：**未固定时两块联动**，拖任一块另一块保持相对
///   位置一起走；只有点图钉生成的快照窗才是独立、可任意拖的（见 `LinkedWindowFollower`）。
/// * 因此「独立窗口」依然是必须的：两块各自画自己的玻璃、中间留真实空隙，
///   联动靠通知同步 frame，不是把它们塞回同一个窗口。
///
/// ★ 这一块的高度与宽度都由内容算：高度给 `SearchPanelSizing`（上沿固定、向下长），
///   宽度取窗口宽度。它不再参与「搜索窗总高」的加法，页面与 `SearchView` 之间
///   没有任何共享状态。
struct SearchResultsPanelView: View {
    @ObservedObject var model: AppModel
    /// 这块窗口的「显示 / 收起 / 尺寸变化」都要叫一声。
    ///
    /// ★ 2026-10-30 之前只叫「从隐藏变成显示」的这一次，于是它收起之后没人负责
    ///   把搜索框放回原位（抬上去就下不来了）。现在收、放、变高都走同一个回调，
    ///   由控制器统一算一遍位置——**判定只有一处**。
    let onLayoutNeeded: () -> Void
    /// ★ 1.1.68：可见性**真翻转**时通知协调者同步 AppKit 父子窗口关系。
    /// 只在 `if changed` 里发，拖动期间 SwiftUI 反复重算 body 不会每帧触发。
    let onVisibilityChanged: (Bool) -> Void
    /// 即将显示：交给窗口控制器记「刚上屏，这次摆位不要动画」。
    let onWillShow: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var style: SearchGlassStyle {
        SearchGlass.style(reduceTransparency: reduceTransparency)
    }

    // MARK: - 派生状态（与页面共用，只算一次）

    private var hasQuery: Bool { !model.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var pending: Bool { hasQuery && !model.canUseDisplayedResults && model.searchFailure == nil }
    private var visibleResults: [SearchResult] {
        hasQuery && model.searchFailure == nil ? model.results : (model.canUseDisplayedResults ? model.results : [])
    }
    private var showsStatus: Bool { !visibleResults.isEmpty || !model.searchWarnings.isEmpty }

    private var context: SearchResultsContext {
        SearchResultsContext(hasQuery: hasQuery,
                             results: visibleResults,
                             pending: pending,
                             showsStatus: showsStatus)
    }

    /// 这一块到底该不该在屏幕上（判定在 Core，界面不自己拼条件）。
    private var isVisible: Bool { model.hasSearchContent }

    // MARK: - 高度

    /// 结果区的高度：**恒定**，与结果条数无关。
    ///
    /// ★★ 2026-10-28 报障（原话）：「搜索结果的区域大小固定，否则切换的时候
    ///   侧边栏大小频繁跳动，影响筛选」。
    ///
    ///   之前这里是 `min(结果数, 7) × 行高 + 44`：搜到 48 条时是一屏 604，
    ///   切到一个空位置就塌成 112，连侧边栏一起缩——正在点的那一行会从指头下面
    ///   移开，等于「筛选中途被换了一块面板」。结果少的时候底下留白，
    ///   而不是把整块缩回去，这既是用户要的，也让「换页」不再带着窗口尺寸动。
    ///
    ///   值只有一处：`SearchModuleLayout.resultsListHeight`（Core，可测）。
    private var expandedHeight: CGFloat {
        SearchModuleLayout.resultsListHeight(rowHeight: SearchLayout.rowHeight)
    }

    /// 打开失败提示条占的高度。它不是结果区的一部分，也不在 `expandedHeight` 里，
    /// 所以必须自己加进窗口高度——否则提示条会被挤成一条窄边，正文整段被切掉。
    private var openFailureBannerHeight: CGFloat {
        model.openFailure == nil ? 0 : SearchLayout.openFailureBannerHeight
    }

    /// 结果模块的总高：**顶部类型条** + 结果区 + 打开失败提示条。
    ///
    /// ★ 类型条 2026-10-28 搬进来（用户：「搜索结果顶部文件类型」），
    ///   少算这一截它就会被模块底边裁掉一半——而它是常驻的。
    private var contentModuleHeight: CGFloat {
        SearchModuleLayout.typeBarHeight + expandedHeight + openFailureBannerHeight
    }

    var body: some View {
        SearchResultsModule(model: model,
                            context: context,
                            style: style,
                            // 结果已在独立窗口里：点一行时搜索框那一侧本来就没有焦点，
                            // 这里没有「交还焦点」的事可做。
                            leaveSearchField: {},
                            openSettings: openSettings,
                            selectType: { model.selectTypeBarSegment($0) },
                            pin: { model.pinCurrentResults() })
        .frame(maxWidth: .infinity)
        .frame(height: contentModuleHeight)
        .background(SearchPanelSizing(height: contentModuleHeight, animate: !reduceMotion).frame(width: 0, height: 0))
        .background(SearchResultsPanelVisibility(visible: isVisible,
                                                onLayoutNeeded: onLayoutNeeded,
                                                onVisibilityChanged: onVisibilityChanged,
                                                onWillShow: onWillShow)
            .frame(width: 0, height: 0))
    }

    /// 打开独立设置窗口（与搜索框那一侧的入口同义）。
    private func openSettings() {
        NSApp.activate(ignoringOtherApps: true)
        SettingsWindow.shared.show(model: model, page: .search)
    }
}

/// 「结果窗口该不该显示」这件事的落地处。
///
/// ★ 为什么不放在控制器里盯 `model.query`：可见性本身是**算出来的**
///   （`SearchModuleLayout.showsContentModule`），在 AppKit 那侧再算一遍
///   就是第二份真相，两边迟早不一致（表现为「有关键词但结果窗不出现」）。
///   SwiftUI 算好传下来，这里只做 `orderFront/orderOut`，再把「变了」通知出去。
private struct SearchResultsPanelVisibility: NSViewRepresentable {
    let visible: Bool
    let onLayoutNeeded: () -> Void
    let onVisibilityChanged: (Bool) -> Void
    /// 即将显示：让窗口控制器记下「刚上屏，这次摆位不要动画」。
    let onWillShow: () -> Void

    /// ★★ 2026-11-08：原来**每次** `updateNSView` 都无条件 `onLayoutNeeded()`。
    ///   SwiftUI 在拖动期间会反复重算 body，于是每帧都排一次 `layoutForResults()`
    ///   —— 两段 0.18s 动画被不断打断，正是「拖动时明显的动画卡顿」的第二条链。
    ///   用 coordinator 记住上一次的值，只在可见性真的翻转时通知。
    final class Coordinator {
        var lastVisible: Bool?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        let changed = context.coordinator.lastVisible != visible
        context.coordinator.lastVisible = visible
        // 延到下一拍：`updateNSView` 可能在布局过程中被调用，
        // 此时改窗口的显隐会触发重入（表现为窗口闪烁或半张图）。
        DispatchQueue.main.async {
            guard let panel = view.window as? NSPanel else { return }
            if visible {
                onWillShow()
                panel.orderFront(nil)
            } else if panel.isVisible {
                panel.orderOut(nil)
            } else {
                return   // 已经是「不显示」，再通知一次没有意义
            }
            if changed {
                // ★ 1.1.68：先同步父子窗口关系，再算位置。
                onVisibilityChanged(visible)
                onLayoutNeeded()
            }
        }
    }
}

/// 结果那一块窗口的控制器。
///
/// 三件它必须自己管、别人管不了的事：
/// 1. **拖动开关**：未固定时这块是 child window，**不是把手**（`isMovableByWindowBackground`
///    由 Core `WindowGroupPolicy` 判为 false）；唯一把手是搜索框，整体移动交给 WindowServer。
///    只有点图钉生成的快照窗才允许按住背景任意拖；
/// 2. **摆放**：由协调者按 `SearchWindowLift` 算好传进来；
/// 3. **谁是 key**：点进来之后 `model.resultsWindowIsKey` 要为真，
///    否则键盘路由会以为「焦点还在输入框」，↑↓ 与空格全部落空。
///
/// ★★ 2026-11-08 第三次真机反馈（用户原话）：「只有固定以后才能拖动，否则就是整体移动」。
///   1.1.68 曾让结果窗自己可拖、再靠 `sendEvent` 把背景 mouseDown 转发给父窗，
///   结果帧日志出现两段 `FIELD_DID_MOVE=0 / RESULTS_DID_MOVE=27、26`：点到结果行或
///   筛选条时事件被 AppKit 交给窗口自身，结果窗被单独拖走、父窗一帧没动。
///   转发链因此整条删除，改为从源头关掉这块窗的拖动能力。
@MainActor
final class SearchResultsPanelController {
    let panel: NSPanel
    private let model: AppModel
    /// 正在程序化摆位。
    ///
    /// ★ 原来是一个「设 true → 下一拍设回 false」的抑制标志，动画一上来就失效：
    ///   `animator().setFrame` 的通知在标志复位**之后**继续发，于是每次自动摆位都被记成
    ///   「用户拖过」，之后的自动摆位全部停摆（首屏就把结果钉死在错误位置）。
    ///   现在用动画的 `completionHandler` 收尾，覆盖整段动画。
    private var isPlacing = false
    /// 这块窗有没有被摆过一次（初始 frame 在 (0,0)，见 `place`）。
    private var hasPlacedOnce = false
    /// 窗口刚刚从「不在屏上」变成「在屏上」。
    ///
    /// ★ 这是「搜索框被拖走之后，结果从上一次的位置飞过来」的直接判据：
    ///   拖动期间结果窗可能被收起，再显示时它还停在上一次的位置；
    ///   若接着走 0.18s 动画，看起来就是从旧位置飞过来。刚上屏那一次一律不做动画。
    private var justAppeared = false
    /// 这一轮用户亲手拖过没有。
    ///
    /// ★ 2026-11-08 起它**不再**是「停止自动摆位」的理由：联动语义下拖这块窗会把
    ///   搜索框一起带走，两块仍保持相对位置，协调者照样可以重摆。
    ///   保留这个字段只用于「本轮发生过人手拖动」的记录与取证。
    /// ★★ 判据是「鼠标按着的时候移动了」，不是「移动过」（见 `PointerButton`）。
    private(set) var userMoved = false
#if DEBUG
    /// 每一条 `didMove` 的判定依据（`[isPlacing, 鼠标按下]`），只给取证用。
    private(set) var moveTrace: [[Int]] = []
#endif
    private var observers: [NSObjectProtocol] = []

    init(model: AppModel) {
        self.model = model
        // ★ 初建高度就用**固定高度**（不是「先给个 112 再撑开」）：
        //   固定高度下每次搜索面板都该是这个尺寸，先小后大会让每一次搜索都
        //   演一遍「面板长出来」的动画，看起来像界面在抖。
        let fixedHeight = SearchModuleLayout.resultsModuleHeight(rowHeight: SearchLayout.rowHeight)
        panel = SearchResultsPanel(contentRect: NSRect(x: 0, y: 0, width: 680, height: fixedHeight),
                                   styleMask: [.borderless], backing: .buffered, defer: false)
        if AppEnvironment.isPreview, let width = ProcessInfo.processInfo.environment["FF_UI_WIDTH"].flatMap(Double.init) {
            panel.setContentSize(NSSize(width: min(900, max(640, width)), height: fixedHeight))
        }
        panel.title = "闪寻"
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // 与搜索框那一块同一条：窗口自己没有任何表面，玻璃由模块画；
        // 透明窗的阴影按窗口矩形算，会把圆角外画成一整块方影。
        panel.hasShadow = false
        panel.level = .floating
        panel.hidesOnDeactivate = false
        // ★★ 用户契约「只有固定以后才能拖动，否则就是整体移动」：未固定的结果窗
        //   是 child window，**不许**自己被拖走。判据只在 Core 一处，App 不另写一套。
        //   1.1.68 这里写 true，配合跨窗口事件转发，真机被单独拖走（帧日志 27/26 帧）。
        panel.isMovableByWindowBackground =
            WindowGroupPolicy.mayDragResultsWindowIndependently(isPinnedSnapshot: false)
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.minSize = NSSize(width: 640, height: SearchModuleLayout.typeBarHeight)
        panel.maxSize = NSSize(width: 900, height: 620)
        panel.appearance = AppEnvironment.previewAppearance
        let host = NSHostingView(rootView: SearchResultsPanelView(model: model,
                                                                  onLayoutNeeded: { [weak self] in
            self?.onLayoutNeeded?()
        }, onVisibilityChanged: { [weak self] visible in
            self?.onVisibilityChanged?(visible)
        }, onWillShow: { [weak self] in
            // 窗口即将显示：紧接着的那次摆位不做动画（位置可能还是上一次的）。
            self?.justAppeared = true
        }))
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = host
        observe()
    }

    /// 显示 / 收起 / 高度变化都通知协调者重排一次（它才知道搜索框在哪、屏幕有多高）。
    ///
    /// ★ 「放不放下」和「搜索框抬不抬」是**同一个决定**，所以摆位只在协调者那一处算。
    var onLayoutNeeded: (() -> Void)?

    /// ★ 1.1.68：可见性真翻转时让协调者挂/解绑 child window。
    /// 联动本身由 WindowServer 负责，这里不再有「拖结果窗通知协调者追赶」的回调。
    var onVisibilityChanged: ((Bool) -> Void)?

    /// 是否正在程序化摆位。协调者判断「这次移动要不要联动」时要读。
    var isAutoPlacing: Bool { isPlacing }

    /// 新一轮搜索开始（快捷键唤起）：撤销「用户拖过」的记忆。
    func beginSession() {
        userMoved = false
    }

    /// 按「此刻有没有内容」同步显示状态。
    ///
    /// 与 `SearchResultsPanelVisibility` 是同一条规则的另一条触发路径：
    /// 那条管「内容变了」，这条管「窗口刚被叫出来」。两边都只做 orderFront/orderOut，
    /// 重复调用没有副作用。
    func refreshVisibility(hasContent: Bool) {
        if hasContent {
            show()
        } else {
            hide()
        }
    }

    /// 由协调者算好的位置，照搬。
    ///
    /// ★ 位置**只在协调者那一处算**：它同时知道搜索框（可能被抬起）、屏幕可见区
    ///   和这块窗口的高度。旧代码把「贴到搜索框下方」写在这、把「放不下时往上顶」
    ///   也写在这，于是「结果压在搜索框上」成了唯一出路（2026-10-30 报障）。
    /// ★ 三样都得摆，不只是 y：这块窗口是 `new` 出来的，初值在 (0,0)——
    ///   只对 y 的话它会贴在屏幕**左下角**，看起来像「结果跑到别处去了」。
    func place(_ frame: NSRect, animated: Bool) {
        guard frame != panel.frame else { return }
        // ★ 起点离目标太远就**不做动画**（2026-11-29 两次报障）：
        //   ① 首次摆位：这块窗刚 new 出来，初始 frame 在 (0,0) → 从屏幕左下角飞过来；
        //   ② 搜索框被拖走之后再出结果：窗里存的还是**上一次**的位置 → 从上一次的位置飞过来。
        //   这两种都不是"平滑移动"，用户要的是"直接出现在该在的地方"。
        //   只有小范围位移（结果窗被抬高、结果增减导致的高度变化）才值得那 0.18s。
        //
        //   距离判据而不是"是否首次/是否可见"：结果窗是搜索框的 child window，
        //   拖动搜索框时 WindowServer 会把它一起带走，所以「真正需要动画」的时候
        //   起点与目标的距离本来就很小；距离大 ⇔ 位置是陈旧的。
        let jump = hypot(frame.origin.x - panel.frame.origin.x,
                         frame.origin.y - panel.frame.origin.y)
        let tooFarToAnimate = jump > 120
        let appeared = justAppeared
        justAppeared = false
        let firstPlacement = !hasPlacedOnce
        hasPlacedOnce = true
        isPlacing = true
        if animated && !firstPlacement && !tooFarToAnimate && !appeared && panel.isVisible {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                // ★ display: false（2026-11-28）：结果窗动的往往是位置 + 高度，
                // 逐帧同步重绘这块玻璃内容会让「换位置/展开」明显掉帧。
                // 层-backed 视图由 CA 插值，动画结束再落地。
                panel.animator().setFrame(frame, display: false)
            } completionHandler: { [weak self] in
                Task { @MainActor in self?.isPlacing = false }
            }
        } else {
            panel.setFrame(frame, display: false)
            DispatchQueue.main.async { [weak self] in self?.isPlacing = false }
        }
    }

    func show() {
        guard !panel.isVisible else { return }
        // 刚上屏：紧接着的那次摆位不做动画（它可能还停在上一次的位置）。
        justAppeared = true
        panel.orderFront(nil)
    }

    func hide() {
        guard panel.isVisible else { return }
        let wasKey = panel.isKeyWindow
        panel.orderOut(nil)
        // 结果窗一收，键盘必须回到搜索框：不交还的话用户接着打字一个字都进不去。
        if wasKey { NotificationCenter.default.post(name: .focusFlashFindField, object: nil) }
    }

    private func observe() {
        let center = NotificationCenter.default
        // ★★ 四个闭包都必须自己声明「我在主线程上」。
        //
        // `queue: .main` 在运行期已经把这段放主线程了，但闭包类型本身是 `@Sendable`
        // （非隔离的），编译期看不见那件事 —— 于是里面每一次读写 `@MainActor` 状态都
        // 是一条隔离违规。2026-11-01 全量重编抓到 7 条：`moveTrace` / `isPlacing` /
        // `userMoved` / `onLayoutNeeded` / `setKeyFlag`。而 `userMoved`（结果窗还贴不贴回
        // 搜索框）与 `setKeyFlag`（键盘归谁的判据）都在这条线上，不能靠运气。
        //
        // ★ 用 `MainActor.assumeIsolated` 而**不是** `Task { @MainActor in }`：
        //   后者要多跳一拍，而这里读的 `isPlacing` 是「此刻是不是程序在摆位」的即时值。
        //   `didMove` 本来就比动画的 `completionHandler` 更晚（见 `WindowDragIntent` 的注释），
        //   再多一拍就可能读到已经复位成 false 的值，把一次自动摆位记成「用户拖过」——
        //   结果窗从此不再贴回搜索框。时序不能动，所以只声明隔离、不改变调度。
        // ★ 2026-11-08：同步投递（`queue: nil`），别让搜索框慢一帧。
        //   didMove 由 AppKit 在主线程 post，`MainActor.assumeIsolated` 仍成立。
        observers.append(center.addObserver(forName: NSWindow.didMoveNotification,
                                            object: panel, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let dragging = PointerButton.isDown
#if DEBUG
                self.moveTrace.append([self.isPlacing ? 1 : 0, dragging ? 1 : 0])
                if self.moveTrace.count > 12 { self.moveTrace.removeFirst() }
#endif
                // ★★ 1.1.68：这里**不再联动**。父子窗口组由 WindowServer 整体移动；
                //   再在 didMove 里 setFrame 另一块就是第二次提交，必然差一帧。
                //   只保留「本轮发生过人手拖动」的记录与取证。
                if WindowDragIntent.isUserDrag(pointerDown: dragging, autoPlaced: self.isPlacing) {
                    self.userMoved = true
                }
                if dragging {
                    DragFrameTrace.record("RESULTS_DID_MOVE",
                                          results: self.panel.frame.origin,
                                          note: "attached=\(self.panel.parent != nil)")
                }
            }
        })
        // 结果条数不变但高度会变（打开失败提示条显隐）：高度一改，位置就得重算。
        observers.append(center.addObserver(forName: NSWindow.didResizeNotification,
                                            object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.onLayoutNeeded?() }
        })
        observers.append(center.addObserver(forName: NSWindow.didBecomeKeyNotification,
                                            object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.setKeyFlag(true) }
        })
        observers.append(center.addObserver(forName: NSWindow.didResignKeyNotification,
                                            object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.setKeyFlag(false) }
        })
    }

    /// `model` 是 `@Published`：在窗口通知里直接写会在 SwiftUI 更新途中触发
    /// 「Publishing changes from within view updates」，所以推到下一拍。
    private func setKeyFlag(_ isKey: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.model.resultsWindowIsKey != isKey else { return }
            self.model.resultsWindowIsKey = isKey
        }
    }

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }
}

/// 无标题栏的结果窗口：能成为 key（否则键盘路由收不到事件）。
///
/// ★★ 1.1.69：这里**只记日志、绝不转发事件**。用户要的是「未固定时结果窗根本
/// 不能单独拖」，所以拖动能力已由 Core 判据关掉；1.1.68 那条把 mouseDown 转发给
/// 父窗的路子已被真机帧日志否掉（结果窗被单独拖走 27/26 帧，父窗一帧没动）。
/// 保留覆写只为给诊断包留下「用户确实按过结果窗」的时间戳：拖它时应出现
/// `RESULTS_MOUSE_DOWN` 而**不出现** `RESULTS_DID_MOVE`。
/// 事件一律原样交回 `super`，点结果行 / 筛选条 / 按钮的行为完全不变。
private final class SearchResultsPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown {
            MainActor.assumeIsolated {
                DragFrameTrace.record("RESULTS_MOUSE_DOWN",
                                      results: self.frame.origin,
                                      note: "movable=\(self.isMovableByWindowBackground)")
            }
        }
        super.sendEvent(event)
    }
}
