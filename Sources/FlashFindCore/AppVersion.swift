import Foundation

public enum AppVersion {

    public static func displayText(short: String?) -> String {
        let s = (short ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? "—" : s
    }

    public static var shortVersion: String {
        value(for: "CFBundleShortVersionString") ?? "开发构建"
    }

    public static var current: String {
        guard let short = value(for: "CFBundleShortVersionString") else { return "开发构建" }
        return displayText(short: short)
    }

    public static var machineReadable: String {
        value(for: "CFBundleShortVersionString") ?? "0.0.0-dev"
    }

    private static func value(for key: String) -> String? {
        Bundle.main.infoDictionary?[key] as? String
    }
}
