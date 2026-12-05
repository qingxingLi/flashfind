import Foundation

public enum ResearchButtonDecision {

    public static func isDisabled(keyword: String) -> Bool {
        keyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
