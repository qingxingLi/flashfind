import Foundation
import FlashFindCore

@MainActor
final class MCPAuthorityController {

    private var listener: AuthorityListener?

    private var maintenance: HistoryMaintenance?
    private var maintenanceTimer: Timer?

    private(set) var lastStart: AuthorityListener.StartResult?

    static var socketPath: String {
        #if DEBUG
        if let override = ProcessInfo.processInfo.environment["FF_AUTHORITY_SOCKET"],
           !override.isEmpty {
            return override
        }
        #endif
        return AuthoritySocketPath.current
    }

    private static var sharedReferenceStore: FileReferenceStore?

    private static var sharedHistoryStore: HistoryStore?

    func start(model: AppModel) {
        guard listener == nil else { return }

        if Self.sharedReferenceStore == nil {
            Self.sharedReferenceStore = Self.makeReferenceStore()
        }
        if Self.sharedHistoryStore == nil {
            Self.sharedHistoryStore = Self.makeHistoryStore()
        }

        let maintenance = HistoryMaintenance(store: Self.sharedHistoryStore)
        maintenance.runIfNeeded()
        self.maintenance = maintenance

        maintenanceTimer = Timer.scheduledTimer(withTimeInterval: 3_600,
                                                repeats: true) { _ in
            maintenance.runIfNeeded()
        }
        let service = Self.service(model: model)
        let candidate = AuthorityListener(path: Self.socketPath, service: service)
        let result = candidate.start()
        lastStart = result

        switch result {
        case .listening:
            listener = candidate
        case .ownedByAnotherInstance:

            listener = nil
        case .failed(let reason):
            AuthorityListener.stderrLog("could not start the IPC listener: \(reason)")
            listener = nil
        }
    }

    private static func makeReferenceStore() -> FileReferenceStore? {
        do {
            return try FileReferenceStore(url: FileReferenceStorePath.standard())
        } catch {
            AuthorityListener.stderrLog("could not open the file reference store: \(error)")
            return nil
        }
    }

    private static func makeHistoryStore() -> HistoryStore? {
        do {
            return try HistoryStore(url: HistoryStorePath.standard())
        } catch {
            AuthorityListener.stderrLog("could not open the history store: \(error)")
            return nil
        }
    }

    static func service(model: AppModel) -> RoutingAuthorityService {
        RoutingAuthorityService(
            settings: { [weak model] in
                guard let model else { return .initial }
                return await MainActor.run { AIAccessStore.load(from: model.preferences) }
            },
            sources: { [weak model] in
                guard let model else { return [] }
                return await MainActor.run {

                    let providers = model.aiAccessProviders
                    let scheduler = model.aiAccessScheduler()

                    return model.aiAccessUsableCandidates.map { candidate in
                        var handle: SourceExecutionHandle?
                        if let provider = providers[candidate.id], let scheduler {
                            handle = SourceExecutionHandle(provider: provider, scheduler: scheduler)
                        }
                        return AuthoritySource(id: candidate.id, name: candidate.name, execution: handle)
                    }
                }
            },

            referenceStore: Self.sharedReferenceStore,

            historyStore: Self.sharedHistoryStore)
    }

    func stop() {
        listener?.stop()
        listener = nil
        lastStart = nil
        maintenanceTimer?.invalidate()
        maintenanceTimer = nil
        maintenance = nil
    }

    var helperStatus: MCPHelperStatus { MCPHelperStatus(start: lastStart) }

    func historyEventCount() -> Int? {
        guard let store = Self.sharedHistoryStore else { return nil }
        return try? store.count()
    }

    func clearHistory() -> AIHistoryClearOutcome {
        guard let store = Self.sharedHistoryStore else { return .unavailable }
        do {
            let before = try store.count()
            try store.clear()
            return .cleared(before)
        } catch {

            AuthorityListener.stderrLog("could not clear the history store: \(error)")
            return .failed
        }
    }
}
