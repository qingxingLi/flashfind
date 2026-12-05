import AppKit
import FlashFindCore

@MainActor
final class AppearanceController: ObservableObject {
    @Published var choice: AppearanceChoice = .system

    private let preferences: any ClientPreferences
    private let isPreview: Bool
    private let fixtureMode: Bool

    init(preferences: any ClientPreferences, isPreview: Bool, fixtureMode: Bool) {
        self.preferences = preferences
        self.isPreview = isPreview
        self.fixtureMode = fixtureMode
    }

    var onStatus: (String) -> Void = { _ in }

    func loadFromPreferences() {
        choice = AppearanceChoice.resolve(stored: preferences.string(forKey: AppearanceChoice.storageKey))
    }

    func set(_ newValue: AppearanceChoice) {
        guard !isPreview || fixtureMode else {
            onStatus("UI 预览不修改真实外观设置")
            return
        }
        choice = newValue
        preferences.set(newValue.rawValue, forKey: AppearanceChoice.storageKey)
        apply()
    }

    func apply() {
        NSApp.appearance = nsAppearance(for: choice)
    }

    private func nsAppearance(for choice: AppearanceChoice) -> NSAppearance? {
        switch choice {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}
