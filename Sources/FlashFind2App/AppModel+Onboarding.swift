import AppKit
import SwiftUI
import Combine
import FlashFindCore

extension AppModel {

    var onboardingPreferences: any ClientPreferences { preferences }

    func restartOnboarding() {
        onboardingStore.rerun()
        NSApp.activate(ignoringOtherApps: true)
        OnboardingWindow.shared.show(model: self, startAt: .welcome)
    }

    func presentGuideOrSetup() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "导览与设置向导"
        alert.informativeText = "想快速看一遍闪寻怎么用，还是重新走一遍设置？"
        alert.addButton(withTitle: "观看上手导览")
        alert.addButton(withTitle: "重新运行设置向导")
        alert.addButton(withTitle: "取消")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            TourRunner.shared.start(model: self)
        case .alertSecondButtonReturn:
            restartOnboarding()
        default:
            break
        }
    }

    var onboardingState: OnboardingState {
        OnboardingState.make(shortcutAvailable: shortcutAvailable,
                             shortcutName: globalShortcut.displayName,
                             fullDiskAccessGranted: FullDiskAccess.isGranted,
                             localEnabled: localEnabled,
                             localMode: localSearchMode,
                             localFolderCount: localFolders.count,
                             sources: nasSources)
    }
}
