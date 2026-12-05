import Foundation

public enum SearchRanking {

    public static let matchWeight = 0.72

    public static let recencyWeight = 0.28

    public static let recencyHalfLife: TimeInterval = 180 * 24 * 60 * 60

    public static let undatedRecency = 0.25

    public struct RecencyCurve: Sendable {
        public enum Shape: Sendable { case halfLife, eFolding }
        public let shape: Shape

        public let span: TimeInterval

        public let undated: Double

        public func value(modified: Date?, now: Date) -> Double {
            guard let modified else { return undated }
            let age = now.timeIntervalSince(modified)

            guard age > 0 else { return 1 }
            switch shape {
            case .halfLife: return pow(0.5, age / span)
            case .eFolding: return exp(-age / span)
            }
        }
    }

    public static let guiRecency = RecencyCurve(shape: .halfLife, span: recencyHalfLife,
                                                undated: undatedRecency)

    public static let mcpLocateRecency = RecencyCurve(shape: .eFolding, span: 30 * 86_400,
                                                      undated: 0)

    public static func recency(modified: Date?, now: Date) -> Double {
        guiRecency.value(modified: modified, now: now)
    }

    public static func recency(modified: Date?, now: Date, curve: RecencyCurve) -> Double {
        curve.value(modified: modified, now: now)
    }

    public static func score(match: Double, modified: Date?, now: Date) -> Double {
        let clamped = min(max(match, 0), 1)
        return matchWeight * clamped + recencyWeight * recency(modified: modified, now: now)
    }

    public static func composite(match: Double, recency: Double,
                                 matchWeight: Double, recencyWeight: Double) -> Double {
        matchWeight * min(max(match, 0), 1) + recencyWeight * min(max(recency, 0), 1)
    }

    public static func rank(name: String, path: String, query: String) -> Int {

        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return 3 }
        return SearchMatch.evaluate(name: name, path: path, query: trimmed).grade.legacyRank
    }

    public static func score(name: String, path: String = "", query: String,
                             modified: Date?, now: Date) -> (rank: Int, match: SearchMatchGrade, score: Double) {
        let evaluation = SearchMatch.evaluate(name: name, path: path, query: query)
        return (evaluation.grade.legacyRank, evaluation.grade,
                score(match: evaluation.value, modified: modified, now: now))
    }
}
