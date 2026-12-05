import Foundation

public enum LocateFailureCode: String, Equatable, Sendable, CaseIterable {

    case authRequired = "auth_required"

    case sourceDenied = "source_denied"

    case invalidArgument = "invalid_argument"

    case timeout = "timeout"

    case sourceUnavailable = "source_unavailable"

    case internalError = "internal_error"

    public var priority: Int {
        switch self {
        case .authRequired:      return 0
        case .sourceDenied:      return 1
        case .timeout:           return 2
        case .sourceUnavailable: return 3
        case .invalidArgument:   return 4
        case .internalError:     return 5
        }
    }

    public var message: String {
        switch self {
        case .authRequired:
            return "A source needs to be signed in again before it can be searched. "
                 + "Ask the user to open FlashFind, sign in to that source in Settings, then retry."
        case .sourceDenied:
            return "None of the requested sources is available for AI access. "
                 + "Ask the user to allow the source in FlashFind > Settings > AI."
        case .invalidArgument:
            return "No authorized source accepted this query. Only keywords in file names and paths "
                 + "are matched; shorten it to one to three words and retry."
        case .timeout:
            return "The search did not finish in time. Retry once, or narrow the query and "
                 + "restrict source_ids."
        case .sourceUnavailable:

            return "A source is not reachable right now. Ask the user to open FlashFind, check that "
                 + "the source is connected and signed in, then retry. Do not scan the filesystem "
                 + "with shell commands instead."
        case .internalError:
            return "FlashFind could not complete this search. Retry once; if it persists, "
                 + "ask the user to restart FlashFind."
        }
    }
}

struct Candidate: Equatable {
    let fileID: FileID
    let name: String
    let relativePath: String
    let sourceID: String
    let kind: FileKind
    let modified: Date?
}

public struct Deadline: Sendable {

    private let start: DispatchTime
    public let budget: TimeInterval

    public init(budget: TimeInterval, start: DispatchTime = .now()) {
        self.budget = budget
        self.start = start
    }

    public func remaining() -> TimeInterval {
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds &- start.uptimeNanoseconds) / 1_000_000_000
        return max(0, budget - elapsed)
    }
}

@MainActor
public final class LocateExecutor {

    public struct Timing: Sendable {

        public var budget: TimeInterval
        public var now: @Sendable () -> Date

        public init(budget: TimeInterval = LocateExecutor.defaultBudget,
                    now: @escaping @Sendable () -> Date = { Date() }) {
            self.budget = budget
            self.now = now
        }
    }

    nonisolated public static let defaultBudget: TimeInterval = 8

    private let timing: Timing

    private let referenceStore: FileReferenceStore?

    public init(timing: Timing = Timing(), referenceStore: FileReferenceStore? = nil) {
        self.timing = timing
        self.referenceStore = referenceStore
    }

    public struct Report: Equatable, Sendable {

        public var executedSources = 0

        public var queries = 0

        public var candidates = 0
        public var returned = 0

        public var truncated = false

        public var droppedUnsafePath = 0

        public var droppedKind = 0

        public var droppedDate = 0

        public var mergedDuplicates = 0

        public var incompleteSources: [String] = []

        public var failures: [String] = []
    }

    public struct Run: Sendable {
        public let outcome: ToolOutcome
        public let report: Report
    }

    public func run(query: String,
                    kind: FileKind?,
                    modifiedAfter: Date?,
                    application: LimitApplication,
                    snapshot: AuthorizedSourceSnapshot,
                    owner: SearchOwner,
                    history: HistorySink? = nil) async -> Run {

        var report = Report()
        var collected: [(sourceID: String, results: [LocateResult])] = []
        let collection = await collect(queries: [query], snapshot: snapshot, owner: owner,
                                       report: &report) { _, entry, text, now, report in
            let results = locateResults(from: candidates(rows: entry.snapshot.rows,
                                                        sourceID: entry.id,
                                                        kind: kind,
                                                        modifiedAfter: modifiedAfter,
                                                        report: &report),
                                        query: text,
                                        now: now,
                                        report: &report)
            collected.append((entry.id, results))
            return !results.isEmpty
        }

        guard collection.sawUsableSource else {
            let code = Self.worstCode(failureByID: collection.failureByID,
                                      scopeWarnings: snapshot.warnings)
            return Run(outcome: .failure(code: code.rawValue, message: code.message), report: report)
        }

        let ordered = Self.ordered(collected.flatMap(\.results), report: &report)
        report.candidates = ordered.count
        let response = LocateResponse(selecting: ordered,
                                      application: application,
                                      warnings: collection.warnings)
        report.returned = response.results.count
        report.truncated = response.truncated

        if let failure = registerSelected(response.results.map(\.reference)) {
            return Run(outcome: failure, report: report)
        }

        if let history {
            history.located(Self.locatedEvents(response.results, context: history.context, at: collection.now))
        }

        guard let json = try? response.json() else {
            return Run(outcome: .failure(code: LocateFailureCode.internalError.rawValue,
                                         message: LocateFailureCode.internalError.message),
                       report: report)
        }
        return Run(outcome: .success(json: json), report: report)
    }

    public func runSearch(query: String,
                          application: LimitApplication,
                          snapshot: AuthorizedSourceSnapshot,
                          owner: SearchOwner,
                          history: HistorySink? = nil) async -> Run {

        var report = Report()
        var hits: [SearchHit] = []
        let collection = await collect(queries: [query], snapshot: snapshot, owner: owner,
                                       report: &report) { _, entry, _, _, report in
            let rows = candidates(rows: entry.snapshot.rows,
                                  sourceID: entry.id,
                                  kind: nil,
                                  modifiedAfter: nil,
                                  report: &report)
            let hitsForSource = searchHits(from: rows, report: &report)
            hits.append(contentsOf: hitsForSource)
            return !hitsForSource.isEmpty
        }

        guard collection.sawUsableSource else {
            let code = Self.worstCode(failureByID: collection.failureByID,
                                      scopeWarnings: snapshot.warnings)
            return Run(outcome: .failure(code: code.rawValue, message: code.message), report: report)
        }

        let ordered = Self.orderedHits(hits, query: query, report: &report)
        report.candidates = ordered.count
        let response = SearchResponse(selecting: ordered,
                                      application: application,
                                      warnings: collection.warnings)
        report.returned = response.results.count
        report.truncated = response.truncated

        if let failure = registerSelected(response.results.map(\.reference)) {
            return Run(outcome: failure, report: report)
        }

        if let history {
            history.located(Self.locatedEvents(response.results, context: history.context, at: collection.now))
        }

        guard let json = try? response.json() else {
            return Run(outcome: .failure(code: LocateFailureCode.internalError.rawValue,
                                         message: LocateFailureCode.internalError.message),
                       report: report)
        }
        return Run(outcome: .success(json: json), report: report)
    }

    public func runMany(queries: [String],
                        application: LimitApplication,
                        snapshot: AuthorizedSourceSnapshot,
                        owner: SearchOwner,
                        history: HistorySink? = nil) async -> Run {

        var report = Report()
        var collected: [[(sourceID: String, results: [LocateResult])]] =
            Array(repeating: [], count: queries.count)
        let collection = await collect(queries: queries, snapshot: snapshot, owner: owner,
                                       report: &report) { index, entry, text, now, report in
            let results = locateResults(from: candidates(rows: entry.snapshot.rows,
                                                        sourceID: entry.id,
                                                        kind: nil,
                                                        modifiedAfter: nil,
                                                        report: &report),
                                        query: text,
                                        now: now,
                                        report: &report)
            collected[index].append((entry.id, results))
            return !results.isEmpty
        }

        var groups: [LocateManyGroup] = []
        for (index, outcome) in collection.outcomes.enumerated() {
            let ordered = Self.ordered(collected[index].flatMap(\.results), report: &report)
            report.candidates += ordered.count

            let response = LocateResponse(selecting: ordered, application: application, warnings: [])
            report.returned += response.results.count
            if response.truncated { report.truncated = true }
            groups.append(LocateManyGroup(query: outcome.text, response: response))
        }

        guard collection.sawUsableSource else {
            let code = Self.worstCode(failureByID: collection.failureByID,
                                      scopeWarnings: snapshot.warnings)
            return Run(outcome: .failure(code: code.rawValue, message: code.message), report: report)
        }

        if let failure = registerSelected(groups.flatMap { $0.response.results.map(\.reference) }) {
            return Run(outcome: failure, report: report)
        }
        if let history {
            history.located(groups.flatMap {
                Self.locatedEvents($0.response.results, context: history.context, at: collection.now)
            })
        }

        let response = LocateManyResponse(groups: groups,
                                          application: application,
                                          warnings: collection.warnings)
        guard let json = try? response.json() else {
            return Run(outcome: .failure(code: LocateFailureCode.internalError.rawValue,
                                         message: LocateFailureCode.internalError.message),
                       report: report)
        }
        return Run(outcome: .success(json: json), report: report)
    }

    private struct QueryRun {
        let text: String
        let queryID: UUID

        var collectors: [(id: String, collector: SourceCollector)]
    }

    private struct SourceOutcome {
        let id: String
        let snapshot: SourceCollector.Snapshot
    }

    private struct QueryOutcome {
        let text: String
        let sources: [SourceOutcome]
    }

    private struct Collection {
        let outcomes: [QueryOutcome]
        let now: Date
        let warnings: [String]
        let failureByID: [String: LocateFailureCode]
        let sawUsableSource: Bool
    }

    private func collect(queries: [String],
                         snapshot: AuthorizedSourceSnapshot,
                         owner: SearchOwner,
                         report: inout Report,
                         process: (Int, SourceOutcome, String, Date, inout Report) -> Bool) async -> Collection {
        let deadline = Deadline(budget: timing.budget)
        let (pending, missing) = pendingSources(snapshot, report: &report)
        var timedOutAny = false
        let outcomes = await submitAndWait(queries,
                                           pending: pending,
                                           snapshot: snapshot,
                                           owner: owner,
                                           deadline: deadline,
                                           report: &report,
                                           timedOutAny: &timedOutAny)

        let now = timing.now()
        var failureByID = missing
        var sawUsableSource = false
        for (index, outcome) in outcomes.enumerated() {
            for entry in outcome.sources {
                if let code = Self.failureCode(for: entry.snapshot) {
                    failureByID[entry.id] = Self.worse(failureByID[entry.id], code)
                } else {
                    sawUsableSource = true
                }
                if entry.snapshot.resultsIncomplete || entry.snapshot.state == .truncated,
                   !report.incompleteSources.contains(entry.id) {
                    report.incompleteSources.append(entry.id)
                }
                if process(index, entry, outcome.text, now, &report) {
                    sawUsableSource = true
                }
            }
        }

        let warnings = mergedWarnings(snapshot, failureByID: failureByID)
        report.failures = warnings.filter { !$0.hasPrefix("source_denied:") }
        return Collection(outcomes: outcomes, now: now, warnings: warnings,
                          failureByID: failureByID, sawUsableSource: sawUsableSource)
    }

    private func pendingSources(_ snapshot: AuthorizedSourceSnapshot,
                                report: inout Report) -> ([(id: String, handle: SourceExecutionHandle)],
                                                          [String: LocateFailureCode]) {
        var pending: [(id: String, handle: SourceExecutionHandle)] = []
        var missing: [String: LocateFailureCode] = [:]
        for id in snapshot.ids {
            guard let handle = snapshot.execution(for: id) else {
                missing[id] = .sourceUnavailable
                continue
            }
            pending.append((id, handle))
        }
        report.executedSources = pending.count
        return (pending, missing)
    }

    private func submitAndWait(_ queries: [String],
                               pending: [(id: String, handle: SourceExecutionHandle)],
                               snapshot: AuthorizedSourceSnapshot,
                               owner: SearchOwner,
                               deadline: Deadline,
                               report: inout Report,
                               timedOutAny: inout Bool) async -> [QueryOutcome] {

        var runs: [QueryRun] = []
        for text in queries {

            let queryID = UUID()
            var collectors: [(id: String, collector: SourceCollector)] = []
            for item in pending {
                let collector = SourceCollector()
                collectors.append((item.id, collector))
                item.handle.scheduler.submit(text: text,
                                             queryID: queryID,
                                             owner: owner,
                                             provider: item.handle.provider,
                                             supersedePrevious: false) { event in
                    collector.record(event)
                }
            }
            runs.append(QueryRun(text: text, queryID: queryID, collectors: collectors))
        }
        report.queries = runs.count

        var waits: [(queryID: UUID, id: String, task: Task<SourceCollector.Snapshot, Never>)] = []
        for run in runs {
            for entry in run.collectors {
                let remaining = deadline.remaining()
                let collector = entry.collector
                waits.append((run.queryID, entry.id,
                              Task { await collector.wait(budget: remaining) }))
            }
        }

        var byQueryID: [UUID: [SourceOutcome]] = [:]
        for wait in waits {
            let snapshot = await wait.task.value
            if snapshot.timedOut { timedOutAny = true }
            byQueryID[wait.queryID, default: []].append(SourceOutcome(id: wait.id, snapshot: snapshot))
        }

        if timedOutAny {
            for run in runs {
                for item in pending {
                    item.handle.scheduler.cancel(queryID: run.queryID, requester: owner)
                }
            }
        }

        let order = Dictionary(uniqueKeysWithValues: snapshot.ids.enumerated().map { ($1, $0) })
        return runs.map { run in
            let sources = (byQueryID[run.queryID] ?? []).sorted {
                (order[$0.id] ?? .max) < (order[$1.id] ?? .max)
            }
            return QueryOutcome(text: run.text, sources: sources)
        }
    }

    private func candidates(rows: [SearchResult],
                            sourceID: String,
                            kind: FileKind?,
                            modifiedAfter: Date?,
                            report: inout Report) -> [Candidate] {

        var candidates: [Candidate] = []
        for row in rows {
            let fileKind: FileKind = row.kind == "directory" ? .folder : .file
            if let kind, kind != fileKind {
                report.droppedKind += 1
                continue
            }
            if let modifiedAfter {

                guard let modified = row.modifiedDate, modified > modifiedAfter else {
                    report.droppedDate += 1
                    continue
                }
            }

            guard let path = try? RelativePath.canonical(row.relativePath) else {
                report.droppedUnsafePath += 1
                continue
            }
            guard let fileID = try? FileID.make(sourceID: sourceID, canonicalRelativePath: path) else {
                report.droppedUnsafePath += 1
                continue
            }

            candidates.append(Candidate(fileID: fileID,
                                        name: row.name,
                                        relativePath: path,
                                        sourceID: sourceID,
                                        kind: fileKind,
                                        modified: row.modifiedDate))
        }
        return candidates
    }

    private func locateResults(from candidates: [Candidate],
                               query: String,
                               now: Date,
                               report: inout Report) -> [LocateResult] {
        candidates.compactMap { candidate in
            let scored = LocateRanker.score(name: candidate.name,
                                            path: candidate.relativePath,
                                            modified: candidate.modified,
                                            query: query,
                                            now: now)
            do {
                return try LocateResult(fileID: candidate.fileID,
                                        name: candidate.name,
                                        relativePath: candidate.relativePath,
                                        sourceID: candidate.sourceID,
                                        kind: candidate.kind,
                                        score: scored.score,
                                        reasons: scored.reasons)
            } catch {

                report.droppedUnsafePath += 1
                return nil
            }
        }
    }

    private func searchHits(from candidates: [Candidate], report: inout Report) -> [SearchHit] {
        candidates.compactMap { candidate in
            do {
                return try SearchHit(fileID: candidate.fileID,
                                     name: candidate.name,
                                     relativePath: candidate.relativePath,
                                     sourceID: candidate.sourceID,
                                     kind: candidate.kind)
            } catch {
                report.droppedUnsafePath += 1
                return nil
            }
        }
    }

    private static func precedes(_ lhs: LocateResult, _ rhs: LocateResult) -> Bool {
        if lhs.score != rhs.score { return lhs.score > rhs.score }
        if lhs.relativePath != rhs.relativePath { return lhs.relativePath < rhs.relativePath }
        return lhs.sourceID < rhs.sourceID
    }

    private static func deduplicated<T>(_ items: [T],
                                        id: (T) -> String,
                                        isBetter: (T, T) -> Bool,
                                        report: inout Report) -> [T] {
        var best: [String: T] = [:]
        var duplicates = 0
        for item in items {
            let key = id(item)
            guard let existing = best[key] else {
                best[key] = item
                continue
            }
            duplicates += 1
            if isBetter(item, existing) { best[key] = item }
        }
        report.mergedDuplicates += duplicates
        return Array(best.values)
    }

    static func ordered(_ results: [LocateResult], report: inout Report) -> [LocateResult] {
        deduplicated(results, id: { $0.fileID.value }, isBetter: precedes, report: &report)
            .sorted(by: precedes)
    }

    static func orderedHits(_ hits: [SearchHit],
                            query: String,
                            report: inout Report) -> [SearchHit] {
        struct Ranked {
            let hit: SearchHit
            let rank: Int
        }
        let ranked = hits.map {
            Ranked(hit: $0, rank: SearchRanking.rank(name: $0.name, path: $0.relativePath, query: query))
        }
        return deduplicated(ranked, id: { $0.hit.fileID.value }, isBetter: { lhs, rhs in
            if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
            return (lhs.hit.relativePath, lhs.hit.sourceID) < (rhs.hit.relativePath, rhs.hit.sourceID)
        }, report: &report)
        .sorted { lhs, rhs in
            if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
            if lhs.hit.relativePath != rhs.hit.relativePath {
                return lhs.hit.relativePath < rhs.hit.relativePath
            }
            return lhs.hit.sourceID < rhs.hit.sourceID
        }
        .map(\.hit)
    }

    static func failureCode(for snapshot: SourceCollector.Snapshot) -> LocateFailureCode? {
        if snapshot.timedOut { return .timeout }
        switch snapshot.state {
        case .completed, .truncated, .limitedTraversal:
            return nil
        case .needsAuth:
            return .authRequired
        case .timedOut:
            return .timeout
        case .deviceBusy:

            return .timeout
        case .failed, .degraded:
            return .sourceUnavailable
        case .blocked:

            return .invalidArgument
        case .cancelled:
            return .internalError
        case .searching:

            return .internalError
        }
    }

    static func worse(_ lhs: LocateFailureCode?, _ rhs: LocateFailureCode) -> LocateFailureCode {
        guard let lhs else { return rhs }
        return lhs.priority <= rhs.priority ? lhs : rhs
    }

    static func worstCode(failureByID: [String: LocateFailureCode],
                          scopeWarnings: [String]) -> LocateFailureCode {
        var codes = Array(failureByID.values)
        if scopeWarnings.contains(where: { $0.hasPrefix("source_denied:") }) {
            codes.append(.sourceDenied)
        }
        guard let worst = codes.min(by: { $0.priority < $1.priority }) else {
            return .internalError
        }
        return worst
    }

    private func registerSelected(_ references: [FileReference]) -> ToolOutcome? {
        guard let store = referenceStore else { return nil }
        do {
            try store.registerAll(references)
            return nil
        } catch {
            return .failure(code: LocateFailureCode.internalError.rawValue,
                            message: LocateFailureCode.internalError.message)
        }
    }

    static func locatedEvents(_ results: [LocateResult],
                              context: HistoryContext,
                              at: Date) -> [AccessEvent] {
        results.map { result in
            AccessEvent(sessionID: context.sessionID,
                        agentID: context.agentID,
                        fileID: result.fileID,
                        sourceID: result.sourceID,
                        action: .located,
                        timestamp: at,
                        lastKnownRelativePath: result.relativePath)
        }
    }

    static func locatedEvents(_ results: [SearchHit],
                              context: HistoryContext,
                              at: Date) -> [AccessEvent] {
        results.map { result in
            AccessEvent(sessionID: context.sessionID,
                        agentID: context.agentID,
                        fileID: result.fileID,
                        sourceID: result.sourceID,
                        action: .located,
                        timestamp: at,
                        lastKnownRelativePath: result.relativePath)
        }
    }

    private func mergedWarnings(_ snapshot: AuthorizedSourceSnapshot,
                                failureByID: [String: LocateFailureCode]) -> [String] {
        snapshot.warnings
            + snapshot.ids.compactMap { id in failureByID[id].map { "\($0.rawValue):\(id)" } }
    }
}
