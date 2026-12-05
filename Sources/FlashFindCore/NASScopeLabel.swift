import Foundation

public enum NASScopeLabel {
    public static let wholeRoot = "/"
    public static let wholeRootName = "全部目录"

    public static func text(for scope: String) -> String {
        if scope == wholeRoot { return wholeRootName }
        if let volume = volumeRootName(scope) { return volume }
        return scope.hasPrefix("/") ? String(scope.dropFirst()) : scope
    }

    public static func volumeRootName(_ scope: String) -> String? {
        let parts = scope.split(separator: "/", omittingEmptySubsequences: true)
        guard parts.count == 2, parts[0].hasPrefix("vol"),
              let volume = Int(parts[0].dropFirst(3)), Int(parts[1]) != nil else { return nil }
        return "存储空间 \(volume)"
    }

    public static func isWholeRoot(_ scope: String) -> Bool {
        scope == wholeRoot
    }
}
