import Foundation

public struct RecentHit: Equatable, Sendable {

    public let fileID: FileID
    public let sourceID: String
    public let name: String
    public let relativePath: String

    public let lastSeen: Date

    public init(fileID: FileID,
                sourceID: String,
                name: String,
                relativePath: String,
                lastSeen: Date) {
        self.fileID = fileID
        self.sourceID = sourceID
        self.name = name
        self.relativePath = relativePath
        self.lastSeen = lastSeen
    }

    var payload: AuthorityWire.Value {
        .object([AuthorityWire.ResponseKey.fileID: .string(fileID.value),
                 AuthorityWire.ResponseKey.sourceID: .string(sourceID),
                 AuthorityWire.ResponseKey.name: .string(name),
                 AuthorityWire.ResponseKey.relativePath: .string(relativePath),
                 AuthorityWire.ResponseKey.lastSeen:
                     .string(MetadataResponse.utcFormatter.string(from: lastSeen))])
    }
}

public struct RecentResponse: Equatable, Sendable {

    public let results: [RecentHit]
    public let truncated: Bool
    public let limitApplied: Int
    public let warnings: [String]

    public init(selecting hits: [RecentHit],
                application: LimitApplication,
                warnings: [String]) {
        self.results = Array(hits.prefix(application.applied))
        self.truncated = hits.count > application.applied
        self.limitApplied = application.applied
        self.warnings = warnings
    }

    public func payload() -> AuthorityWire.Value {
        .object([AuthorityWire.ResponseKey.results: .array(results.map(\.payload)),
                 AuthorityWire.ResponseKey.truncated: .bool(truncated),
                 AuthorityWire.ResponseKey.limitApplied: .int(limitApplied),
                 AuthorityWire.ResponseKey.warnings: .array(warnings.map { .string($0) })])
    }

    public func json() throws -> String {
        try AuthorityWire.jsonString(payload())
    }
}

public enum RecentExecutor {

    public struct Report: Equatable, Sendable {

        public var candidates = 0
        public var returned = 0
        public var truncated = false

        public var skipped: [String] = []

        public var historyUnavailable = false
    }

    public struct Run: Sendable {
        public let outcome: ToolOutcome
        public let report: Report
    }

    public static func run(withinDays: Int?,
                           application: LimitApplication,
                           snapshot: AuthorizedSourceSnapshot,
                           history: HistoryStore?,
                           references: FileReferenceStore?,
                           now: Date = Date()) -> Run {

        var report = Report()

        guard let history else {
            report.historyUnavailable = true

            let response = RecentResponse(selecting: [], application: application,
                                          warnings: ["recent_unavailable"])
            guard let json = try? response.json() else {
                return Run(outcome: Self.failure, report: report)
            }
            return Run(outcome: .success(json: json), report: report)
        }

        var hits: [RecentHit] = []
        var seen = Set<String>()
        var offset = 0
        var scanned = 0

        let target = application.applied + 1

        let scanBudget = max(application.applied * 8, 64)

        while hits.count < target && scanned < scanBudget {

            let need = max(target - hits.count, 8)
            let events: [AccessEvent]
            do {
                events = try history.recentDistinct(limit: need,
                                                    sourceIDs: snapshot.ids,
                                                    withinDays: withinDays,
                                                    now: now,
                                                    offset: offset)
            } catch {

                return Run(outcome: Self.failure, report: report)
            }

            if events.isEmpty { break }
            offset += events.count
            scanned += events.count
            report.candidates = scanned

            for event in events {
                guard seen.insert(event.fileID.value).inserted else { continue }

                let resolved = references.flatMap { try? $0.lookup(event.fileID) }
                guard let resolved, resolved.sourceID == event.sourceID else {
                    report.skipped.append("stale_file_id:\(event.fileID.value)")
                    continue
                }

                hits.append(RecentHit(fileID: event.fileID,
                                      sourceID: resolved.sourceID,
                                      name: (resolved.canonicalRelativePath as NSString).lastPathComponent,
                                      relativePath: resolved.canonicalRelativePath,
                                      lastSeen: event.timestamp))

                if hits.count >= target { break }
            }
        }

        let response = RecentResponse(selecting: hits,
                                      application: application,
                                      warnings: report.skipped)
        report.returned = response.results.count
        report.truncated = response.truncated
        guard let json = try? response.json() else {
            return Run(outcome: Self.failure, report: report)
        }
        return Run(outcome: .success(json: json), report: report)
    }

    private static var failure: ToolOutcome {
        .failure(code: "internal_error",
                 message: "FlashFind could not read its file history.")
    }
}
