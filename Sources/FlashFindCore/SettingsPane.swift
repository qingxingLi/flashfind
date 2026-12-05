import Foundation

public enum SettingsPane: String, CaseIterable, Identifiable, Sendable {
    case general = "通用"
    case search = "搜索"
    case ai = "AI"
    case advanced = "高级"

    public var id: String { rawValue }
}

public enum SettingsWindowTitle {
    public static let text = "设置"
}
