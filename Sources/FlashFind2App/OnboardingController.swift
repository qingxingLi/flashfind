import Foundation
import FlashFindCore

@MainActor
final class OnboardingController: ObservableObject {
    @Published private(set) var step: OnboardingStep
    @Published private(set) var activationRevision = 0

    let store: OnboardingStore
    private let facts: () -> OnboardingState

    init(preferences: any ClientPreferences,
         startAt: OnboardingStep = .welcome,
         facts: @escaping () -> OnboardingState) {
        self.store = OnboardingStore(preferences: preferences)
        self.step = startAt
        self.facts = facts
    }

    var state: OnboardingState { facts() }
    var summary: [OnboardingSummaryLine] { OnboardingProgress.summary(state) }
    var currentStepSatisfied: Bool { OnboardingProgress.isSatisfied(step, in: state) }
    var index: Int { step.rawValue + 1 }
    var count: Int { OnboardingStep.count }

    func advance() {
        guard let next = step.next else { return }
        step = next
        store.rememberStep(step)
    }

    func goBack() {
        guard let previous = step.previous else { return }
        step = previous
        store.rememberStep(step)
    }

    func noteStepLeft() { store.rememberStep(step) }

    func finish() { store.markCompleted() }

    func noteAppBecameActive() { activationRevision += 1 }
}
