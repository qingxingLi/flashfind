import Foundation

public final class HistorySink: Sendable {

    public let context: HistoryContext

    public var lastFailure: String? { lastFailureBox.snapshot }

    private let lastFailureBox = LockedBox<String?>(nil)
    private let store: HistoryStore?

    public init(store: HistoryStore?, context: HistoryContext) {
        self.store = store
        self.context = context
    }

    public func located(_ events: [AccessEvent]) {
        guard let store, !events.isEmpty else { return }
        do {
            try store.recordLocatedAll(events)
        } catch {
            note(error)
        }
    }

    public func metadata(_ event: AccessEvent) {
        guard let store else { return }
        do {
            try store.recordMetadata(event)
        } catch {
            note(error)
        }
    }

    private func note(_ error: Error) {
        let text = String(describing: error)
        lastFailureBox.snapshot = text
    }
}

public final class HistoryMaintenance: Sendable {

    public static let dayLength: TimeInterval = 86_400

    private let lastRun = LockedBox<TimeInterval?>(nil)
    private let store: HistoryStore?

    public init(store: HistoryStore?) {
        self.store = store
    }

    @discardableResult
    public func runIfNeeded(now: Date = Date()) -> Bool {
        let stamp = now.timeIntervalSince1970

        let shouldRun = lastRun.update { previous -> Bool in
            if let previous, stamp - previous < Self.dayLength { return false }
            previous = stamp
            return true
        }
        guard shouldRun else { return false }

        _ = try? store?.prune(now: now)
        return true
    }
}
