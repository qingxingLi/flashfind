import AppKit
import SwiftUI
import FlashFindCore

@MainActor
final class QuitHoldController {
    @MainActor static let shared = QuitHoldController()

    private var monitor: Any?
    private var timer: Timer?
    private var startedAt: Date?
    private var panel: NSPanel?
    private let ringState = QuitHoldRingState()

    func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(
            matching: [.keyDown, .keyUp, .flagsChanged]) { [weak self] event in
            let swallow = MainActor.assumeIsolated { () -> Bool in
                guard let self else { return false }
                return self.handle(event: event) == nil
            }
            return swallow ? nil : event
        }
    }

    private func handle(event: NSEvent) -> NSEvent? {
        switch event.type {
        case .keyDown:
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let others = flags.intersection([.shift, .option, .control])
            let isQuit = QuitHoldPolicy.isQuitKeyDown(
                keyCode: event.keyCode,
                hasCommand: flags.contains(.command),
                hasOtherModifiers: !others.isEmpty,
                isRepeat: event.isARepeat)
            guard isQuit else { return event }
            if startedAt == nil { beginHold() }
            return nil
        case .keyUp:
            if event.keyCode == QuitHoldPolicy.quitKeyCode { cancelHold() }
            return event
        case .flagsChanged:
            if !event.modifierFlags.contains(.command) { cancelHold() }
            return event
        default:
            return event
        }
    }

    private func beginHold() {
        startedAt = Date()
        ringState.progress = 0
        showPanel()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: QuitHoldPolicy.tickInterval,
                                     repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    private func tick() {
        guard let startedAt else { return }
        if !NSEvent.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.command) {
            cancelHold()
            return
        }
        let value = QuitHoldPolicy.progress(elapsed: Date().timeIntervalSince(startedAt))
        ringState.progress = value
        if QuitHoldPolicy.shouldTerminate(progress: value) { finishQuit() }
    }

    private func finishQuit() {
        timer?.invalidate()
        timer = nil
        hidePanel()
        NSApplication.shared.terminate(nil)
    }

    private func cancelHold() {
        timer?.invalidate()
        timer = nil
        startedAt = nil
        ringState.progress = 0
        hidePanel()
    }

    private func showPanel() {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        if let screen = NSScreen.main {
            let visible = screen.visibleFrame
            var frame = panel.frame
            frame.origin = CGPoint(x: visible.midX - frame.width / 2,
                                   y: visible.midY - frame.height / 2)
            panel.setFrame(frame, display: false)
        }
        panel.orderFrontRegardless()
    }

    private func hidePanel() { panel?.orderOut(nil) }

    private func makePanel() -> NSPanel {
        let size = CGSize(width: 176, height: 132)
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        let hosting = NSHostingView(rootView: QuitHoldRing(state: ringState))
        hosting.frame = NSRect(origin: .zero, size: size)
        panel.contentView = hosting
        return panel
    }
}

@MainActor
final class QuitHoldRingState: ObservableObject {
    @Published var progress: Double = 0
}

private struct QuitHoldRing: View {
    @ObservedObject var state: QuitHoldRingState

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
            VStack(spacing: 10) {
                ZStack {
                    Circle()
                        .stroke(Color(nsColor: .separatorColor), lineWidth: 4)
                    Circle()
                        .trim(from: 0, to: max(0.001, state.progress))
                        .stroke(Color(nsColor: .controlAccentColor),
                                style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .frame(width: 52, height: 52)
                Text("长按关闭闪寻")
                    .font(.system(size: 12))
                    .foregroundStyle(Color(nsColor: .labelColor))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .frame(width: 176, height: 132)
    }
}
