import AppKit
import FlashFindCore

extension AppModel {

    func checkForUpdates() {
        guard !updateChecking else { return }
        updateChecking = true
        updateOutcome = nil
        let current = AppVersion.shortVersion
        Task { @MainActor [weak self] in
            let outcome = await UpdateCheck.evaluate(current: current)
            guard let self else { return }
            self.updateOutcome = outcome
            self.updateChecking = false
        }
    }

    func openReleasePage(for outcome: UpdateCheck.Outcome) {
        guard let url = UpdateCheckText.link(for: outcome) else { return }
        NSWorkspace.shared.open(url)
    }
}
