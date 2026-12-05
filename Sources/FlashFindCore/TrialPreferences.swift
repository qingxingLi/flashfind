import Foundation

/// 试用包需要跨启动保留的偏好。试用包其余设置仍走内存，保持每次验收干净开始。
///
/// 这里集中列出 key 前缀，避免再出现「新手引导修好了、NAS 来源又忘了加」的问题。
public enum TrialPreferences {
    public static let persistentKeyPrefixes: [String] = [
        OnboardingStore.Key.prefix,
        NASSourcePersistence.prefix,
    ]

    public static func make(memoryValues: [String: Any] = [:],
                            suiteName: String) -> PartlyPersistentClientPreferences {
        PartlyPersistentClientPreferences(memoryValues: memoryValues,
                                          suiteName: suiteName,
                                          persistentKeyPrefixes: persistentKeyPrefixes)
    }
}
