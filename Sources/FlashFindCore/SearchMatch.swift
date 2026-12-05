import Foundation

public enum SearchMatchGrade: Int, Comparable, Sendable, CaseIterable {

    case none = 0

    case pathOnly = 1

    case typo = 2

    case partial = 3

    case subsequence = 4

    case terms = 5

    case prefix = 6

    case exact = 7

    public static func < (lhs: SearchMatchGrade, rhs: SearchMatchGrade) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public var legacyRank: Int {
        switch self {
        case .exact: return 0
        case .prefix: return 1
        case .terms: return 2
        case .pathOnly: return 3
        case .subsequence, .partial, .typo, .none: return 4
        }
    }
}

public struct SearchMatchScore: Equatable, Sendable {
    public let grade: SearchMatchGrade

    public let value: Double

    public init(grade: SearchMatchGrade, value: Double) {
        self.grade = grade
        self.value = value
    }

    public static let none = SearchMatchScore(grade: .none, value: 0)
}

public enum SearchMatch {

    public static let minimumCompactness = 0.34

    public static let minimumSubsequenceQueryLength = 3

    public static let minimumTypoQueryLength = 4

    public static func typoTolerance(queryLength: Int) -> Int {
        max(1, queryLength / 5)
    }

    public static let minimumPartialCharacters = 3

    public static let minimumPartialCoverage = 0.6

    public static func evaluate(name: String, path: String = "", query: String) -> SearchMatchScore {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .none }

        let foldedName = RelativePath.normalized(name)
        let foldedQuery = RelativePath.normalized(trimmed)
        guard !foldedQuery.isEmpty else { return .none }

        if foldedName == foldedQuery { return SearchMatchScore(grade: .exact, value: 1.0) }

        if sameNameIgnoringExtension(foldedName, foldedQuery) {
            return SearchMatchScore(grade: .exact, value: 1.0)
        }
        if foldedName.hasPrefix(foldedQuery) { return SearchMatchScore(grade: .prefix, value: 0.90) }

        let terms = foldedQuery.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        if !terms.isEmpty, terms.allSatisfy({ foldedName.contains($0) }) {
            return SearchMatchScore(grade: .terms, value: 0.76)
        }

        let nameCharacters = Array(foldedName)
        let queryCharacters = Array(foldedQuery)
        if queryCharacters.count >= minimumSubsequenceQueryLength {
            let run = orderedRun(nameCharacters, queryCharacters)
            if run.matched == queryCharacters.count {

                let compactness = matchesAtWordStarts(nameCharacters, queryCharacters)
                    ? 1 : Double(run.matched) / Double(run.span)

                if compactness >= minimumCompactness {
                    return SearchMatchScore(grade: .subsequence, value: 0.54 + 0.20 * compactness)
                }

            } else if run.matched >= minimumPartialCharacters, terms.count == 1 {

                let coverage = Double(run.matched) / Double(queryCharacters.count)
                if coverage >= minimumPartialCoverage {
                    let compactness = Double(run.matched) / Double(run.span)
                    let room = (coverage - minimumPartialCoverage) / (1 - minimumPartialCoverage)
                    return SearchMatchScore(grade: .partial, value: 0.46 + 0.05 * room + 0.01 * compactness)
                }
            }
        }

        if let distance = typoDistance(name: foldedName, query: foldedQuery) {
            let tolerance = typoTolerance(queryLength: foldedQuery.count)
            let closeness = 1.0 - Double(distance) / Double(tolerance + 1)

            return SearchMatchScore(grade: .typo, value: 0.42 + 0.03 * closeness)
        }

        if !path.isEmpty {
            let foldedPath = RelativePath.normalized(path)
            if !terms.isEmpty, terms.allSatisfy({ foldedPath.contains($0) }) {
                return SearchMatchScore(grade: .pathOnly, value: 0.40)
            }
        }

        return .none
    }

    static func sameNameIgnoringExtension(_ name: String, _ query: String) -> Bool {
        let nsName = name as NSString
        let ext = nsName.pathExtension
        guard !ext.isEmpty, ext.contains(where: { $0.isLetter }) else { return false }
        let base = nsName.deletingPathExtension
        guard base != name else { return false }
        return base == query
    }

    struct OrderedRun {
        let matched: Int
        let first: Int
        let last: Int

        var span: Int { first < 0 ? 0 : last - first + 1 }
    }

    static func orderedRun(_ name: [Character], _ query: [Character]) -> OrderedRun {
        var queryIndex = 0
        var first = -1
        var last = -1
        for (offset, character) in name.enumerated() {
            guard queryIndex < query.count else { break }
            guard character == query[queryIndex] else { continue }
            if first < 0 { first = offset }
            last = offset
            queryIndex += 1
        }
        return OrderedRun(matched: queryIndex, first: first, last: last)
    }

    static func matchesAtWordStarts(_ name: [Character], _ query: [Character]) -> Bool {
        var queryIndex = 0
        for (offset, character) in name.enumerated() {
            guard queryIndex < query.count else { break }
            guard character == query[queryIndex] else { continue }
            let startsWord = offset == 0 || !isWordCharacter(name[offset - 1])
            guard startsWord else { continue }
            queryIndex += 1
        }
        return queryIndex == query.count
    }

    static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber
    }

    static func typoDistance(name: String, query: String) -> Int? {
        guard query.count >= minimumTypoQueryLength, !query.contains(" ") else { return nil }
        let tolerance = typoTolerance(queryLength: query.count)
        var best: Int?
        for word in words(of: name) {

            guard abs(word.count - query.count) <= tolerance else { continue }
            let distance = editDistance(word, query, limit: tolerance)
            guard distance <= tolerance else { continue }
            if best.map({ distance < $0 }) ?? true { best = distance }
        }
        return best
    }

    static func words(of text: String) -> [String] {
        text.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    }

    static func editDistance(_ lhs: String, _ rhs: String, limit: Int) -> Int {
        let a = Array(lhs), b = Array(rhs)
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var previous = Array(0...b.count)
        var current = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            current[0] = i
            var rowMinimum = current[0]
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
                rowMinimum = min(rowMinimum, current[j])
            }
            if rowMinimum > limit { return limit + 1 }
            swap(&previous, &current)
        }
        return previous[b.count]
    }
}
