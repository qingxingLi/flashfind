import Foundation

public enum NASMasterSwitch {

    public static let storageKey = "ff2.multiNAS.enabled"
    public static let legacyKey = "ff2.enabled"

    public static func resolve(stored: Bool?, legacy: Bool?) -> Bool {
        if let stored { return stored }
        if let legacy { return legacy }
        return true
    }
}
