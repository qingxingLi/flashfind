import Foundation

public enum TourPinnedClosePolicy {
    public static func targets(tourPinnedID: UUID?, openIDs: [UUID]) -> [UUID] {
        guard let tourPinnedID, openIDs.contains(tourPinnedID) else { return [] }
        return [tourPinnedID]
    }
}
