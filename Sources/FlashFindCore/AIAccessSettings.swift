import Foundation

public struct AIAccessSettings: Equatable, Sendable {

    public let isEnabled: Bool
    public let allowedSources: Set<String>

    public static let initial = AIAccessSettings(isEnabled: false, allowedSources: [])

    public init(isEnabled: Bool = false, allowedSources: Set<String> = []) {
        self.isEnabled = isEnabled
        self.allowedSources = allowedSources
    }

    public var canSave: Bool { !isEnabled || !allowedSources.isEmpty }

    public func settingEnabled(_ value: Bool) -> AIAccessSettings {
        AIAccessSettings(isEnabled: value, allowedSources: allowedSources)
    }

    public func settingSource(_ id: String, allowed: Bool) -> AIAccessSettings {
        var next = allowedSources
        if allowed { next.insert(id) } else { next.remove(id) }
        return AIAccessSettings(isEnabled: isEnabled, allowedSources: next)
    }

    public func pruned(against existing: Set<String>) -> AIAccessSettings {
        let remaining = allowedSources.intersection(existing)
        return AIAccessSettings(isEnabled: isEnabled && !remaining.isEmpty,
                                allowedSources: remaining)
    }

    public func decision(requested: [String]?, existing: Set<String>) -> PermissionDecision {
        PermissionPolicy.decision(mcpEnabled: isEnabled,
                                  allowedSources: allowedSources,
                                  requested: requested,
                                  existing: existing)
    }
}

public enum AIAccessStore {

    public static let enabledKey = "ff2.aiAccess.enabled.v1"
    public static let sourcesKey = "ff2.aiAccess.sources.v1"

    public static func load(from preferences: any ClientPreferences) -> AIAccessSettings {
        let enabled = preferences.object(forKey: enabledKey) as? Bool ?? false
        let sources = Set(preferences.stringArray(forKey: sourcesKey) ?? [])
        let settings = AIAccessSettings(isEnabled: enabled, allowedSources: sources)

        return settings.canSave ? settings : .initial
    }

    @discardableResult
    public static func save(_ settings: AIAccessSettings, to preferences: any ClientPreferences) -> Bool {
        guard settings.canSave else { return false }
        preferences.set(settings.isEnabled, forKey: enabledKey)
        preferences.set(settings.allowedSources.sorted(), forKey: sourcesKey)
        return true
    }
}
