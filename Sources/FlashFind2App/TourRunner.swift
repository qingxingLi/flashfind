import AppKit
import SwiftUI
import FlashFindCore

@MainActor
final class TourRunner: ObservableObject {
    static let shared = TourRunner()

    enum Phase: Equatable {
        case playing
        case waitingForNext
        case finished
    }

    @Published private(set) var step: TourScript.Step = .search
    @Published private(set) var phase: Phase = .playing
    @Published private(set) var running = false
    private var onEnd: (() -> Void)?

    @Published private(set) var highlight: CGRect?

    @Published private(set) var cursorPoint: CGPoint = .zero

    @Published private(set) var clickToken = 0
    @Published private(set) var captionFrame: CGRect = .zero

    private weak var model: AppModel?

    private var isolated = false

    private var layout = TourRunner.tourLayout()
    private var dimPanel: NSPanel?
    private var cursorPanel: NSPanel?
    private var captionPanel: NSPanel?
    private var ticker: Timer?
    private var playTask: Task<Void, Never>?

    private var startupTask: Task<Void, Never>?
    private var finishTask: Task<Void, Never>?

    private var runToken = TourRunToken()

    private(set) var tourPinnedID: UUID?

    var stepNumber: Int { step.rawValue + 1 }
    var stepCount: Int { TourScript.stepCount }
    var canGoNext: Bool { phase == .waitingForNext }

    var isIsolatedRunning: Bool { running && isolated }

    func start(model: AppModel, isolated: Bool = false, onEnd: (() -> Void)? = nil) {
        guard !running else { return }
        startupTask?.cancel(); startupTask = nil
        finishTask?.cancel(); finishTask = nil
        let token = runToken.begin()
        self.onEnd = onEnd
        self.model = isolated ? nil : model
        self.isolated = isolated
        layout = Self.tourLayout()
        running = true
        phase = .playing
        step = .search
        cursorPoint = CGPoint(x: (NSScreen.main?.frame.midX ?? 700) + 120,
                              y: (NSScreen.main?.frame.minY ?? 0) + 140)
        if isolated {

            TourDemoSurface.shared.show()
        } else {
            model.enterTourDemo()
            NotificationCenter.default.post(name: .showFlashFind2, object: nil)
        }
        showPanels()
        startTicker()

        startupTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard let self, self.runToken.accepts(token), self.running else { return }

            self.captionPanel?.makeKeyAndOrderFront(nil)
            SearchWindowRegistry.shared.resignFieldFocus()
            self.play(step)
        }
    }

    func stop() {
        let end = onEnd
        onEnd = nil
        startupTask?.cancel(); startupTask = nil
        finishTask?.cancel(); finishTask = nil
        runToken.invalidate()
        playTask?.cancel(); playTask = nil
        ticker?.invalidate(); ticker = nil
        if let tourPinnedID {
            PinnedResultsWindows.shared.setTourPresentation(false, id: tourPinnedID)
            PinnedResultsWindows.shared.close(tourPinnedID)
            self.tourPinnedID = nil
        }
        dimPanel?.orderOut(nil); dimPanel = nil
        cursorPanel?.orderOut(nil); cursorPanel = nil
        captionPanel?.orderOut(nil); captionPanel = nil
        running = false
        phase = .finished
        if isolated {

            TourDemoSurface.shared.hide()
        } else {
            model?.exitTourDemo()
        }
        model = nil
        isolated = false
        highlight = nil
        end?()
    }

    func next() {
        guard running, phase == .waitingForNext else { return }
        guard let nextStep = TourScript.Step(rawValue: step.rawValue + 1) else { return finish() }
        step = nextStep
        play(nextStep)
    }

    func userExit() { stop() }

    private func finish() {
        phase = .finished
        refresh()
        let token = runToken.generation
        finishTask?.cancel()
        finishTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1500))
            guard let self, self.runToken.accepts(token), self.running else { return }
            self.stop()
        }
    }

    private func play(_ step: TourScript.Step) {
        playTask?.cancel()
        phase = .playing
        refresh()
        playTask = Task { @MainActor [weak self] in
            guard let self else { return }

            let target = self.cursorTarget(for: step)
            withAnimation(.easeInOut(duration: 0.55)) { self.cursorPoint = target }
            try? await Task.sleep(for: .milliseconds(620))
            guard !Task.isCancelled else { return }

            self.clickToken += 1
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled else { return }

            await self.perform(step)
            guard !Task.isCancelled else { return }
            try? await Task.sleep(for: .milliseconds(320))
            guard !Task.isCancelled else { return }

            self.captionPanel?.makeKeyAndOrderFront(nil)
            SearchWindowRegistry.shared.resignFieldFocus()
            self.phase = .waitingForNext
        }
    }

    private func perform(_ step: TourScript.Step) async {
        if isolated {

            switch step {
            case .search:
                var typed = ""
                for character in "音乐" {
                    try? await Task.sleep(for: .milliseconds(260))
                    typed.append(character)
                    TourDemoSurface.shared.type(typed)
                }
            case .location:
                TourDemoSurface.shared.selectMusicLocation()
            case .fileType:
                TourDemoSurface.shared.selectMusicType()
            case .select:
                TourDemoSurface.shared.selectFirstRow()
            case .pin:
                TourDemoSurface.shared.pin()
            case .close:
                TourDemoSurface.shared.closePinned()
            }
            return
        }
        guard let model else { return }
        switch step {
        case .search:

            model.tourDemoQuery = ""
            for character in "音乐" {
                try? await Task.sleep(for: .milliseconds(260))
                model.tourDemoQuery.append(character)
                model.changedQuery()
            }
        case .location:
            model.tourSelectMusicLocation()
        case .fileType:
            model.tourSelectMusicType()
        case .select:
            model.tourSelectFirstRow()
        case .pin:
            model.pinCurrentResults()
            tourPinnedID = PinnedResultsWindows.shared.topMostID
            if let tourPinnedID {
                PinnedResultsWindows.shared.setTourPresentation(true, id: tourPinnedID)
            }
        case .close:
            model.tourClosePinned()
        }
    }

    private static func tourLayout() -> TourLayout {

        let musicSegment = SearchTypeBar.entries.firstIndex { $0.id == "type:music" } ?? 0
        let musicLocation = TourDemo.locations.firstIndex { $0.id == "demo:music" } ?? 0
        return TourLayout(
            typeBarHeight: SearchModuleLayout.typeBarHeight,
            sidebarWidth: SearchModuleLayout.sidebarWidth,
            sidebarRowHeight: SearchModuleLayout.sidebarRowHeight,
            sidebarRowSpacing: 2,
            sidebarPadding: 8,
            rowHeight: SearchLayout.rowHeight,
            listPadding: SearchModuleLayout.resultsListPadding / 2,
            pinSize: ResultsToolbarGeometry.pinButtonSize,
            pinInset: ResultsToolbarGeometry.pinTrailingInset,
            highlightPadding: 8,
            typeSegmentCount: SearchTypeBar.entries.count,
            musicSegmentIndex: musicSegment,
            typeBarInset: SearchModuleLayout.fieldInset - 8,
            typeSegmentSpacing: 4,
            musicLocationRow: musicLocation,
            fieldInsetForPinTrailing: SearchModuleLayout.fieldInset - 10
        )
    }

    private func cursorTarget(for step: TourScript.Step) -> CGPoint {
        let surface = isolated ? TourDemoSurface.shared : nil
        guard let target = step.target,
              let point = TourTargetRect.point(for: target,
                                               field: surface?.fieldFrame ?? SearchWindowRegistry.shared.fieldFrame,
                                               results: surface?.resultsFrame ?? SearchWindowRegistry.shared.resultsFrame,
                                               pinned: surface?.pinnedFrame ?? PinnedResultsWindows.shared.topMostFrame,
                                               layout: layout) else {
            return CGPoint(x: (NSScreen.main?.frame.midX ?? 700), y: (NSScreen.main?.frame.midY ?? 450))
        }
        return point
    }

    private func startTicker() {
        guard ticker == nil else { return }
        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    private func refresh() {
        guard running else { return }
        let target = phase == .finished ? nil : step.target
        let surface = isolated ? TourDemoSurface.shared : nil
        let rect = target.flatMap {
            TourTargetRect.highlight(for: $0,
                                     field: surface?.fieldFrame ?? SearchWindowRegistry.shared.fieldFrame,
                                     results: surface?.resultsFrame ?? SearchWindowRegistry.shared.resultsFrame,
                                     pinned: surface?.pinnedFrame ?? PinnedResultsWindows.shared.topMostFrame,
                                     layout: layout)
        }
        if rect != highlight { highlight = rect }
        placeCaptionPanel()
        if let captionPanel, captionFrame != captionPanel.frame { captionFrame = panelFrame(captionPanel) }
    }

    private func placeCaptionPanel() {
        guard let captionPanel else { return }
        let size = captionPanel.frame.size
        let anchorRect = highlight ?? (isolated ? TourDemoSurface.shared.fieldFrame
                                                : SearchWindowRegistry.shared.fieldFrame)
        let screen = anchorRect.flatMap { rect in
            NSScreen.screens.first { $0.frame.intersects(rect) }
        } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let gap: CGFloat = 16

        var origin: NSPoint
        if let anchorRect {
            origin = NSPoint(x: anchorRect.midX - size.width / 2,
                             y: anchorRect.minY - size.height - gap)
            if origin.y < visible.minY + 12 {
                origin.y = anchorRect.maxY + gap
            }
        } else {
            origin = NSPoint(x: visible.midX - size.width / 2, y: visible.minY + 24)
        }
        origin.x = min(max(origin.x, visible.minX + 12), visible.maxX - size.width - 12)
        origin.y = min(max(origin.y, visible.minY + 12), visible.maxY - size.height - 12)
        guard captionPanel.frame.origin != origin else { return }
        captionPanel.setFrameOrigin(origin)
    }

    private func panelFrame(_ panel: NSPanel) -> CGRect { panel.frame }

    private func showPanels() {
        let screen = NSScreen.main ?? NSScreen.screens.first
        guard let screen else { return }

        if dimPanel == nil {
            let dim = TourPanel(contentRect: screen.frame, styleMask: [.borderless],
                                backing: .buffered, defer: false)
            dim.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue)
            dim.isOpaque = false
            dim.backgroundColor = .clear
            dim.hasShadow = false
            dim.ignoresMouseEvents = false
            dim.hidesOnDeactivate = false
            dim.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            dim.isReleasedWhenClosed = false
            let hosting = NSHostingView(rootView: TourDimView(runner: self, screenFrame: screen.frame))
            hosting.frame = NSRect(origin: .zero, size: screen.frame.size)
            dim.contentView = hosting
            dim.setFrame(screen.frame, display: false)
            dim.orderFrontRegardless()
            dimPanel = dim
        }

        if cursorPanel == nil {
            let cursor = TourPanel(contentRect: screen.frame, styleMask: [.borderless],
                                   backing: .buffered, defer: false)
            cursor.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
            cursor.isOpaque = false
            cursor.backgroundColor = .clear
            cursor.hasShadow = false
            cursor.ignoresMouseEvents = true
            cursor.hidesOnDeactivate = false
            cursor.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            cursor.isReleasedWhenClosed = false
            let hosting = NSHostingView(rootView: TourCursorView(runner: self, screenFrame: screen.frame))
            hosting.frame = NSRect(origin: .zero, size: screen.frame.size)
            cursor.contentView = hosting
            cursor.setFrame(screen.frame, display: false)
            cursor.orderFrontRegardless()
            cursorPanel = cursor
        }

        if captionPanel == nil {
            let size = NSSize(width: 460, height: 104)
            let panel = TourPanel(contentRect: NSRect(origin: .zero, size: size),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.hidesOnDeactivate = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            panel.isReleasedWhenClosed = false
            panel.contentView = NSHostingView(rootView: TourCaptionView(runner: self))
            let origin = NSPoint(x: screen.frame.midX - size.width / 2, y: screen.frame.minY + 32)
            panel.setFrame(NSRect(origin: origin, size: size), display: false)
            panel.orderFrontRegardless()
            captionPanel = panel
            captionFrame = panel.frame
        }
        placeCaptionPanel()
    }
}

final class TourPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

struct TourDimView: View {
    @ObservedObject var runner: TourRunner
    let screenFrame: CGRect

    var body: some View {
        GeometryReader { geo in
            ZStack {
                dimLayer(size: geo.size)
                if let rect = runner.highlight.map({ toView($0, size: geo.size) }) {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.accentColor, lineWidth: 2.5)
                        .frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX, y: rect.midY)

                    let card = toView(runner.captionFrame, size: geo.size)
                    if card.midY < rect.midY {
                        arrow(from: CGPoint(x: card.midX, y: card.maxY),
                              to: CGPoint(x: rect.midX, y: rect.minY))
                    } else {
                        arrow(from: CGPoint(x: card.midX, y: card.minY),
                              to: CGPoint(x: rect.midX, y: rect.maxY))
                    }
                }
            }
        }
        .ignoresSafeArea()
    }

    private func dimLayer(size: CGSize) -> some View {
        let hole = runner.highlight.map { toView($0, size: size) }
        return Path { path in
            path.addRect(CGRect(origin: .zero, size: size))
            if let hole {
                path.addRoundedRect(in: hole, cornerSize: CGSize(width: 10, height: 10))
            }
        }
        .fill(Color.black.opacity(0.42), style: FillStyle(eoFill: true))
    }

    private func arrow(from start: CGPoint, to end: CGPoint) -> some View {
        let angle = atan2(end.y - start.y, end.x - start.x)
        let size: CGFloat = 12
        return ZStack {
            Path { path in
                path.move(to: start)
                path.addLine(to: end)
            }
            .stroke(Color.accentColor.opacity(0.9), lineWidth: 2)
            Path { path in
                path.move(to: end)
                path.addLine(to: CGPoint(x: end.x - size * cos(angle - 0.45),
                                         y: end.y - size * sin(angle - 0.45)))
                path.addLine(to: CGPoint(x: end.x - size * cos(angle + 0.45),
                                         y: end.y - size * sin(angle + 0.45)))
                path.closeSubpath()
            }
            .fill(Color.accentColor.opacity(0.9))
        }
        .allowsHitTesting(false)
    }

    private func toView(_ rect: CGRect, size: CGSize) -> CGRect {
        CGRect(x: rect.minX - screenFrame.minX,
               y: screenFrame.maxY - rect.maxY,
               width: rect.width,
               height: rect.height)
    }
}

struct TourCursorView: View {
    @ObservedObject var runner: TourRunner
    let screenFrame: CGRect
    @State private var ripple = false

    private var point: CGPoint {
        CGPoint(x: runner.cursorPoint.x - screenFrame.minX,
                y: screenFrame.maxY - runner.cursorPoint.y)
    }

    var body: some View {
        ZStack {

            Circle()
                .stroke(Color.accentColor.opacity(0.55), lineWidth: 2)
                .frame(width: ripple ? 46 : 8, height: ripple ? 46 : 8)
                .opacity(ripple ? 0 : 0.9)
                .position(point)
            Image(systemName: "cursorarrow")
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.55), radius: 2, x: 0, y: 1)
                .position(point)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .onChange(of: runner.clickToken) { _ in
            ripple = false
            withAnimation(.easeOut(duration: 0.38)) { ripple = true }
        }
    }
}

struct TourCaptionView: View {
    @ObservedObject var runner: TourRunner

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(runner.phase == .finished ? "完成" : "第 \(runner.stepNumber) / \(runner.stepCount) 步")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tint)
                Spacer(minLength: 0)
            }
            Text(bodyText)
                .font(.system(size: 13))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Spacer(minLength: 0)
                Button("退出") { runner.userExit() }.controlSize(.small)
                Button("下一步") { runner.next() }
                    .controlSize(.small)
                    .disabled(!runner.canGoNext)
                    .keyboardShortcut(.defaultAction)
            }
            .disabled(runner.phase == .finished)
        }
        .padding(14)
        .frame(width: 460, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.primary.opacity(0.10))
        }
    }

    private var bodyText: String {
        switch runner.phase {
        case .finished:
            return "六个动作都演完了：搜索、换位置、筛类型、选择、钉住、关闭。随时可以再看一次。"
        case .playing:
            return runner.step.caption
        case .waitingForNext:
            return runner.step.caption
        }
    }
}
