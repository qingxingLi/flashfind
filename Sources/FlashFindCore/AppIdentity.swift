import Foundation

public enum AppIdentity {
    public static let productionBundleID = "com.flashfind.v2"
    public static let trialBundleID = "com.flashfind.v2.trial"

    public static var currentBundleID: String {
        if let id = Bundle.main.bundleIdentifier, id.hasPrefix("com.flashfind.") { return id }
        return productionBundleID
    }

    public static var isTrial: Bool {
        isTrialBundleID(currentBundleID)
            || Bundle.main.object(forInfoDictionaryKey: "FlashFindTrialBuild") as? Bool == true
            || Bundle.main.object(forInfoDictionaryKey: "FlashFindAcceptanceRecording") as? String == "1"
    }

    public static func isTrialBundleID(_ id: String) -> Bool {
        id == trialBundleID
    }

    public static func helperBundleID(from appBundleID: String) -> String { appBundleID + ".mcp" }

    public static func keychainService(from appBundleID: String) -> String { appBundleID + ".credentials" }

    public static var currentKeychainService: String { keychainService(from: currentBundleID) }

    public static func handoffBundleID(isTrial: Bool) -> String {
        isTrial ? productionBundleID : currentBundleID
    }
}
