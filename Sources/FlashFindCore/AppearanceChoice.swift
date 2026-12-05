import Foundation

public enum AppearanceChoice: String, CaseIterable, Identifiable, Sendable {
    case system
    case light
    case dark

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    public static let storageKey = "ff2.appearance.v1"

    public static func resolve(stored: String?) -> AppearanceChoice {
        guard let stored, let choice = AppearanceChoice(rawValue: stored) else { return .system }
        return choice
    }
}
