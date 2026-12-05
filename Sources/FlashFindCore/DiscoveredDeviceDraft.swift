import Foundation

public enum DiscoveredDeviceDraft {
    public static func apply(_ device: DiscoveredDevice, to draft: NASSourceConfig) -> NASSourceConfig {
        var draft = draft
        if let vendor = device.vendorHint, draft.vendor != vendor { draft.adoptVendor(vendor) }
        draft.host = device.host
        draft.port = device.port
        draft.normalizeHost()
        if draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !device.name.isEmpty { draft.name = device.name }
        return draft
    }
}
