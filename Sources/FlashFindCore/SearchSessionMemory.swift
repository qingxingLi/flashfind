import Foundation

public enum SearchSessionMemory {
    public static let windowSeconds: TimeInterval = 30

    public static func isWithinMemoryWindow(hiddenAt: Date?, now: Date = Date()) -> Bool {
        guard let hiddenAt else { return false }
        let elapsed = now.timeIntervalSince(hiddenAt)
        return elapsed <= windowSeconds
    }

    public static func shouldRestore(hiddenAt: Date?, hasQuery: Bool, resultsAreValid: Bool,
                                     now: Date = Date()) -> Bool {
        guard isWithinMemoryWindow(hiddenAt: hiddenAt, now: now) else { return false }
        guard hasQuery else { return false }
        return resultsAreValid
    }
}
