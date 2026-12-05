import AppKit
import FlashFindCore

extension AppModel {
    var tourSidebarEntries: [SearchSidebar.Entry] { TourDemo.locations }

    func enterTourDemo() {
        tourDemoActive = true
        tourDemoQuery = ""
        tokenBarBeforeTour = tokenBar
        tokenBar = .empty
        hiddenAt = nil
        displayedQuery = ""
        invalidate()
    }

    func exitTourDemo() {
        tourDemoActive = false
        tourDemoQuery = ""
        tokenBar = tokenBarBeforeTour
        hiddenAt = nil
        invalidate()
    }

    func tourSelectMusicLocation() {
        tokenBar.setLocation(TourDemo.locations[1].target)
        changedQuery()
    }

    func tourSelectMusicType() {
        if let music = SearchFileTypeCatalog.all.first(where: { $0.id == "type:music" }) {
            tokenBar.setFileType(music)
        }
        changedQuery()
    }

    func tourSelectFirstRow() {
        selected = results.first?.id
    }

    func tourClosePinned() {
        let targets = TourPinnedClosePolicy.targets(
            tourPinnedID: TourRunner.shared.tourPinnedID,
            openIDs: PinnedResultsWindows.shared.openIDs)
        for id in targets { PinnedResultsWindows.shared.close(id) }
    }
}
