import Foundation

public enum Limits {

    public static let resultsShown = 200

    public static let folderSearchResults = resultsShown

    public static let folderSearchEntries = 30_000

    public static let mountVerifySeconds: TimeInterval = 2

    public static let deviceProbeCooldown: TimeInterval = 20

    public static let bridgeLineBytes = 2_000_000
}
