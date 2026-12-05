import AppKit
import SwiftUI
import FlashFindCore

@MainActor
final class OnboardingWindow: NSObject, NSWindowDelegate {
    static let shared = OnboardingWindow()

    private var window: NSWindow?
    private var hosting: NSHostingController<AnyView>?
    private var controller: OnboardingController?
    private weak var model: AppModel?

    var isVisible: Bool { window?.isVisible == true }
    var presentedWindow: NSWindow? { isVisible ? window : nil }

    func show(model: AppModel, startAt: OnboardingStep = .welcome) {
        self.model = model
        model.hideSearch()
        let controller = OnboardingController(
            preferences: model.onboardingPreferences,
            startAt: startAt,
            facts: { [weak model] in model?.onboardingState ?? .empty })
        self.controller = controller

        presentWizard(model: model, controller: controller)
    }

    func playTourIfNeeded(model: AppModel, controller: OnboardingController) {
        guard controller.step == .tour else { return }
        guard !TourRunner.shared.running else { return }
        window?.orderOut(nil)
        model.hideSearch()
        TourRunner.shared.start(model: model, isolated: true) { [weak self, weak controller] in
            guard let self, let controller else { return }
            controller.advance()
            controller.noteStepLeft()
            self.presentWizard(model: model, controller: controller)
        }
    }

    private func presentWizard(model: AppModel, controller: OnboardingController) {
        let content = AnyView(OnboardingView(model: model, controller: controller))
        if let hosting, let window {
            hosting.rootView = content
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let hostingController = NSHostingController(rootView: content)
        hosting = hostingController
        let panel = NSWindow(contentViewController: hostingController)
        panel.title = "欢迎使用闪寻"
        panel.styleMask = [.titled, .closable, .fullSizeContentView]
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.setContentSize(NSSize(width: 720, height: 520))
        panel.center()
        window = panel
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func close() {
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        controller?.noteStepLeft()
        window?.orderOut(nil)
        guard !TrialHandoff.isHandingOff else { return }
        restoreSearchPanelIfNeeded(closing: notification.object as? NSWindow, model: model)
    }
}
