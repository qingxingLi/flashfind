import Foundation

public enum LocateRanker {

    public static let nameMatchWeight = 0.65
    public static let recentlyModifiedWeight = 0.15

    public static let modifiedHalfLifeDays = 30.0

    public static let reasonMaxAge: TimeInterval = 30 * 86_400

    public static func nameMatchStrength(rank: Int) -> Double {
        switch rank {
        case 0: return 1.0
        case 1: return 0.75
        case 2: return 0.5
        case 3: return 0.25
        default: return 0.0
        }
    }

    public static func recencyStrength(modified: Date?, now: Date) -> Double {
        SearchRanking.recency(modified: modified, now: now, curve: SearchRanking.mcpLocateRecency)
    }

    public static func score(name: String,
                             path: String,
                             modified: Date?,
                             query: String,
                             now: Date) -> (score: Double, reasons: [LocateReason]) {
        let rank = SearchRanking.rank(name: name, path: path, query: query)
        let nameStrength = nameMatchStrength(rank: rank)

        var reasons: [LocateReason] = []
        if nameStrength > 0 { reasons.append(.nameMatch) }

        let recency = recencyStrength(modified: modified, now: now)
        var score = SearchRanking.composite(match: nameStrength, recency: recency,
                                            matchWeight: nameMatchWeight,
                                            recencyWeight: recentlyModifiedWeight)
        if recency > 0 {

            if let modified, abs(now.timeIntervalSince(modified)) <= reasonMaxAge {
                reasons.append(.recentlyModified)
            }
        }

        let rounded = (score * 1_000_000).rounded() / 1_000_000
        return (min(max(rounded, 0), 1), reasons)
    }
}
