import AppKit
import FlashFindCore

@MainActor
func restoreSearchPanelIfNeeded(closing: NSWindow?, model: AppModel?) {
    let hasOtherVisibleWindow = NSApp.windows.contains { window in
        window !== closing && window.isVisible && window.canBecomeKey
    }
    guard LastWindowClosePolicy.shouldRestoreSearchPanel(hasOtherVisibleWindow: hasOtherVisibleWindow) else {
        return
    }
    model?.showPanel?()
}

@MainActor
@discardableResult
func restorePresentedPreferencesWindow(preferred: NSWindow? = nil) -> Bool {
    let candidates = presentedPreferencesWindows()
    guard let window = candidates.first(where: { $0 === preferred }) ?? candidates.first else { return false }
    window.makeKeyAndOrderFront(nil)
    return true
}

@MainActor
func presentedPreferencesWindows() -> [NSWindow] {
    [NASWizardWindow.shared.presentedWindow, SettingsWindow.shared.presentedWindow,
     OnboardingWindow.shared.presentedWindow]
        .compactMap { $0 }.filter { !$0.isMiniaturized }
}

@MainActor
func raisePresentedPreferencesWindow() {
    NSApp.activate(ignoringOtherApps: true)
    restorePresentedPreferencesWindow()
}

@MainActor
func bringPreferencesForwardAfterSystemPrompt() {
    guard !presentedPreferencesWindows().isEmpty else { return }
    raisePresentedPreferencesWindow()

    Task { @MainActor in
        try? await Task.sleep(nanoseconds: 400_000_000)
        guard !presentedPreferencesWindows().isEmpty else { return }
        raisePresentedPreferencesWindow()
    }
}
