import Foundation

public enum ExperimentalSources {
    public static let storageKey = "ff2.experimentalSources"

    public static func resolve(stored: Bool?) -> Bool { stored ?? false }

    public static func vendors(includingExperimental: Bool) -> [NASSourceConfig.Vendor] {
        let standard = NASSourceConfig.Vendor.selectableVendors
        guard includingExperimental else { return standard }
        var result = standard
        for vendor in NASSourceConfig.Vendor.allCases
        where vendor.hasAdapter && !result.contains(vendor) {
            result.append(vendor)
        }
        return result
    }
}
