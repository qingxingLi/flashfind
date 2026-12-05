import Foundation

public enum ScopeBulkSelection {

    public static func normalized(_ shares: [String]) -> [String] {
        var seen = Set<String>()
        return shares.filter { seen.insert($0).inserted }.sorted()
    }

    public static func isOffered(available: [String]) -> Bool {
        normalized(available).count > 1
    }

    public static func isAllSelected(available: [String], selected: [String]) -> Bool {
        let all = normalized(available)
        guard !all.isEmpty else { return false }
        let chosen = Set(selected)
        return all.allSatisfy { chosen.contains($0) }
    }

    public static func canSelectAll(available: [String], selected: [String]) -> Bool {
        isOffered(available: available) && !isAllSelected(available: available, selected: selected)
    }

    public static func canClearAll(available: [String], selected: [String]) -> Bool {
        let chosen = Set(selected)
        return normalized(available).contains { chosen.contains($0) }
    }

    public static func selectAll(available: [String]) -> [String] {
        normalized(available)
    }

    public static func clearAll() -> [String] { [] }
}
