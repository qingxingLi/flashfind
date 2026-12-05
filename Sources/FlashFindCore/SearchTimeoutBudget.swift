import Foundation

public enum SearchTimeoutBudget {
    public static func queryBudgetMs(seconds: Int) -> Int { max(1, min(120, seconds)) * 1000 }
}
