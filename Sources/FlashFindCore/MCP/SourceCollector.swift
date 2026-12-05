import Foundation

final class SourceCollector: Sendable {

    struct Snapshot: Sendable {
        let rows: [SearchResult]
        let state: ProviderSearchState
        let resultsIncomplete: Bool
        let timedOut: Bool
    }

    private struct State {
        var rows: [SearchResult] = []
        var resultsIncomplete = false
        var outcome: Snapshot?
        var waiter: CheckedContinuation<Snapshot, Never>?
        var timer: Task<Void, Never>?
    }

    private let state = LockedBox(State())

    func record(_ event: ProviderEvent) {
        var resume: CheckedContinuation<Snapshot, Never>?
        state.update { state in
            guard state.outcome == nil else { return }
            state.rows.append(contentsOf: event.results)
            state.resultsIncomplete = state.resultsIncomplete || event.resultsIncomplete
            guard event.isTerminal else { return }
            let snapshot = Snapshot(rows: state.rows,
                                    state: event.state,
                                    resultsIncomplete: state.resultsIncomplete,
                                    timedOut: false)
            state.outcome = snapshot
            resume = state.waiter
            state.waiter = nil
            state.timer?.cancel()
            state.timer = nil
        }
        if let resume, let snapshot = state.snapshot.outcome {
            resume.resume(returning: snapshot)
        }
    }

    func wait(budget: TimeInterval) async -> Snapshot {
        await withCheckedContinuation { continuation in
            var immediate: Snapshot?
            state.update { state in
                if let outcome = state.outcome {
                    immediate = outcome
                } else {
                    state.waiter = continuation
                }
            }
            if let immediate {
                continuation.resume(returning: immediate)
                return
            }

            let task = Task { [weak self] in
                try? await Task.sleep(for: .seconds(budget))
                guard !Task.isCancelled else { return }
                self?.expire()
            }
            state.update { state in
                if state.outcome == nil { state.timer = task } else { task.cancel() }
            }
        }
    }

    private func expire() {
        var resume: CheckedContinuation<Snapshot, Never>?
        state.update { state in
            guard state.outcome == nil else { return }
            let snapshot = Snapshot(rows: state.rows,
                                    state: .searching,
                                    resultsIncomplete: true,
                                    timedOut: true)
            state.outcome = snapshot
            resume = state.waiter
            state.waiter = nil
            state.timer?.cancel()
            state.timer = nil
        }
        if let resume, let snapshot = state.snapshot.outcome {
            resume.resume(returning: snapshot)
        }
    }
}
