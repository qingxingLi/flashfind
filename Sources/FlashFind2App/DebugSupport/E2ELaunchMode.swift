#if DEBUG

import Foundation
import FlashFindCore

struct E2ELaunchMode {

    static var current: E2ELaunchMode? {
        guard ProcessInfo.processInfo.environment["FF_E2E_LAUNCH"] == "1" else { return nil }
        return E2ELaunchMode(environment: ProcessInfo.processInfo.environment)
    }

    let preferences: InMemoryClientPreferences
    let cacheDirectory: URL?

    let isHeadless = true

    private init(environment: [String: String]) {
        preferences = InMemoryClientPreferences(values: Self.decode(environment["FF_E2E_PREFERENCES"]))
        cacheDirectory = environment["FF_E2E_CACHE_DIR"].flatMap {
            $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true)
        }
    }


    private static func decode(_ raw: String?) -> [String: Any] {
        guard let raw, let data = raw.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            if let raw, !raw.isEmpty {
                FileHandle.standardError.write(
                    Data("flashfind-app: FF_E2E_PREFERENCES is not a JSON object, using empty preferences\n".utf8))
            }
            return [:]
        }
        var values: [String: Any] = [:]
        for (key, value) in object {
            switch value {
            case let bool as Bool: values[key] = bool
            case let string as String: values[key] = string
            case let array as [Any]:
                values[key] = array.compactMap { $0 as? String }
            case let number as NSNumber: values[key] = number.intValue
            default: continue
            }
        }
        return values
    }
}

#endif
