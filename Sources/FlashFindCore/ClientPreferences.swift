import Foundation

public protocol ClientPreferences: AnyObject {
    func object(forKey key: String) -> Any?
    func set(_ value: Any?, forKey key: String)
}

extension UserDefaults: ClientPreferences {}

public extension ClientPreferences {
    func string(forKey key: String) -> String? { object(forKey: key) as? String }
    func bool(forKey key: String) -> Bool { object(forKey: key) as? Bool ?? false }
    func stringArray(forKey key: String) -> [String]? { object(forKey: key) as? [String] }
    func data(forKey key: String) -> Data? { object(forKey: key) as? Data }
}

public final class InMemoryClientPreferences: ClientPreferences {
    private var values: [String: Any]
    public init(values: [String: Any] = [:]) { self.values = values }
    public func object(forKey key: String) -> Any? { values[key] }
    public func set(_ value: Any?, forKey key: String) { values[key] = value }
}

/// 大部分 key 留在内存、只让指定前缀落盘的偏好。
///
/// 试用包整体用内存偏好是为了每次验收都从干净状态开始，但新手引导的「已完成」
/// 必须跨进程保留，否则每次退出重开都会被当成首次安装。这里只把
/// `persistentKeyPrefixes` 命中的 key 写进指定 suite，其余仍留在内存，
/// 不改变试用包的隔离语义。
public final class PartlyPersistentClientPreferences: ClientPreferences {
    private let memory: InMemoryClientPreferences
    private let defaults: UserDefaults
    private let persistentKeyPrefixes: [String]

    public init(memoryValues: [String: Any] = [:],
                suiteName: String,
                persistentKeyPrefixes: [String]) {
        memory = InMemoryClientPreferences(values: memoryValues)
        defaults = UserDefaults(suiteName: suiteName) ?? .standard
        self.persistentKeyPrefixes = persistentKeyPrefixes
    }

    private func persists(_ key: String) -> Bool {
        persistentKeyPrefixes.contains { key.hasPrefix($0) }
    }

    public func object(forKey key: String) -> Any? {
        persists(key) ? defaults.object(forKey: key) : memory.object(forKey: key)
    }

    public func set(_ value: Any?, forKey key: String) {
        if persists(key) {
            defaults.set(value, forKey: key)
        } else {
            memory.set(value, forKey: key)
        }
    }
}
