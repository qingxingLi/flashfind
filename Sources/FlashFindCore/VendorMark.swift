import Foundation

public enum VendorMark: String, CaseIterable, Sendable {
    case synology
    case fnos
    case openlist

    public static let designSize: Double = 24
}

public extension NASSourceConfig.Vendor {
    var mark: VendorMark? {
        switch self {
        case .synology: return .synology
        case .fnos: return .fnos
        case .openlist: return .openlist
        default: return nil
        }
    }
}
