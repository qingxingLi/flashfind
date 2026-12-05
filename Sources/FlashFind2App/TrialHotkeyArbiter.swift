import AppKit
import FlashFindCore

enum TrialHotkeyArbiter {
    static var isTrialRunning: Bool {
        !NSRunningApplication.runningApplications(
            withBundleIdentifier: AppIdentity.trialBundleID).isEmpty
    }
}
