import Foundation

public struct AuthoritySource: Equatable, Sendable {

    public let id: String
    public let name: String

    public let execution: SourceExecutionHandle?

    public init(id: String, name: String, execution: SourceExecutionHandle? = nil) {
        self.id = id
        self.name = name
        self.execution = execution
    }

    public static func == (lhs: AuthoritySource, rhs: AuthoritySource) -> Bool {
        lhs.id == rhs.id && lhs.name == rhs.name
    }
}

public struct RoutingAuthorityService: AuthorityServing, Sendable {

    public typealias SettingsReader = @Sendable () async -> AIAccessSettings

    public typealias SourcesReader = @Sendable () async -> [AuthoritySource]

    public typealias Router = @Sendable (String, ToolArguments, PermissionFacts) -> ToolRoutingResult

    private let settings: SettingsReader
    private let sources: SourcesReader
    private let route: Router

    private let timing: LocateExecutor.Timing

    private let referenceStore: FileReferenceStore?

    private let historyStore: HistoryStore?

    public static let defaultRoute: Router = { tool, arguments, facts in
        ToolRouter.route(tool: tool, arguments: arguments, permission: facts)
    }

    public init(settings: @escaping SettingsReader,
                sources: @escaping SourcesReader,
                route: @escaping Router = RoutingAuthorityService.defaultRoute,
                timing: LocateExecutor.Timing = LocateExecutor.Timing(),
                referenceStore: FileReferenceStore? = nil,
                historyStore: HistoryStore? = nil) {
        self.settings = settings
        self.sources = sources
        self.route = route
        self.timing = timing
        self.referenceStore = referenceStore
        self.historyStore = historyStore
    }

    public func handle(_ job: AuthorityJob) async -> ToolOutcome {

        let currentSettings = await settings()
        let currentSources = await sources()

        let facts = PermissionFacts(mcpEnabled: currentSettings.isEnabled,
                                    allowedSources: currentSettings.allowedSources,
                                    existing: Set(currentSources.map(\.id)))

        switch route(job.op.rawValue, AuthorityWire.toolArguments(from: job.arguments), facts) {
        case .failed(let error):
            return .failure(code: error.code, message: error.message)

        case .routed(let request):

            let snapshot = AuthorizedSourceSnapshot(scope: request.scope, registry: currentSources)

            let history = historyStore.flatMap { store in
                job.history.map { HistorySink(store: store, context: $0) }
            }
            return await execute(request, snapshot: snapshot, owner: job.owner, history: history)
        }
    }

    @MainActor
    private func execute(_ request: AuthorityRequest,
                         snapshot: AuthorizedSourceSnapshot,
                         owner: SearchOwner,
                         history: HistorySink?) async -> ToolOutcome {
        switch request.call {
        case .listSources:
            return Self.listSources(snapshot)

        case .locate(let query, let kind, let modifiedAfter, let limit):

            let run = await searchExecutor().run(query: query,
                                                 kind: kind,
                                                 modifiedAfter: modifiedAfter,
                                                 application: limit,
                                                 snapshot: snapshot,
                                                 owner: owner,
                                                 history: history)
            return run.outcome

        case .locateMany(let queries, let perQueryLimit):

            let run = await searchExecutor().runMany(queries: queries,
                                                     application: perQueryLimit,
                                                     snapshot: snapshot,
                                                     owner: owner,
                                                     history: history)
            return run.outcome

        case .search(let query, let limit):

            let run = await searchExecutor().runSearch(query: query,
                                                       application: limit,
                                                       snapshot: snapshot,
                                                       owner: owner,
                                                       history: history)
            return run.outcome

        case .getMetadata(let fileID):

            guard let store = referenceStore else {
                return .failure(code: MetadataExecutor.FailureCode.internalError.rawValue,
                                message: MetadataExecutor.FailureCode.internalError.message)
            }
            let run = await MetadataExecutor(store: store)
                .run(fileID: fileID, snapshot: snapshot, history: history, now: timing.now())
            return run.outcome

        case .recent(let withinDays, let limit):

            let run = RecentExecutor.run(withinDays: withinDays,
                                         application: limit,
                                         snapshot: snapshot,
                                         history: historyStore,
                                         references: referenceStore,
                                         now: timing.now())
            return run.outcome
        }
    }

    @MainActor
    private func searchExecutor() -> LocateExecutor {
        LocateExecutor(timing: timing, referenceStore: referenceStore)
    }

    public enum SourcePathRootKind: String, Equatable, Sendable {
        case filesystemRoot = "filesystem_root"
        case deviceSearchRoot = "device_search_root"

        public static func kind(for sourceID: String) -> SourcePathRootKind {
            sourceID == SearchSource.local.id ? .filesystemRoot : .deviceSearchRoot
        }
    }

    static func listSources(_ snapshot: AuthorizedSourceSnapshot) -> ToolOutcome {

        let entries: [AuthorityWire.Value] = snapshot.namedSources.map { source in
            .object([AuthorityWire.ResponseKey.sourceID: .string(source.id),
                     AuthorityWire.ResponseKey.name: .string(source.name),

                     AuthorityWire.ResponseKey.hasProvider:
                         .bool(snapshot.hasProvider(for: source.id)),
                     AuthorityWire.ResponseKey.pathRootKind:
                         .string(SourcePathRootKind.kind(for: source.id).rawValue)])
        }

        let payload = AuthorityWire.Value.object(
            [AuthorityWire.ResponseKey.sources: .array(entries)])

        guard let json = try? AuthorityWire.jsonString(payload) else {

            return .failure(code: UnixSocketAuthorityLink.internalCode,
                            message: "FlashFind could not describe the source list.")
        }
        return .success(json: json)
    }
}
