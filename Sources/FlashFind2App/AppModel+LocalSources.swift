import AppKit
import SwiftUI
import Combine
import FlashFindCore

extension AppModel {
    func refreshLocalSearchAvailability() { localSources.refreshLocalSearchAvailability() }
    func setLocalSearchMode(_ mode: LocalSearchMode) { localSources.setLocalSearchMode(mode) }
    func removeLocalFolder(_ folder: URL) { localSources.removeLocalFolder(folder) }
    func addLocalFolder() { localSources.addLocalFolder() }
    func localSettingsChanged() { localSources.localSettingsChanged() }
}
