import Foundation

public enum SearchProviderList {

    public static func orderedSourceIDs(localSourceID: String, appSourceID: String,
                                        nasSourceIDs: [String]) -> [String] {
        [localSourceID, appSourceID] + nasSourceIDs.sorted()
    }
}
