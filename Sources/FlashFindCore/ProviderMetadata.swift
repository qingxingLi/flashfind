import Foundation

extension LocalSearchProvider: PathMetadataProviding {

    public func metadata(canonicalRelativePath: String) async -> MetadataOutcome {
        let absolutePath = "/" + canonicalRelativePath

        guard LocalReadScope.allows(absolutePath: absolutePath,
                                    mode: mode,
                                    folders: folders) else {
            return .notFound
        }
        let values: [FileAttributeKey: Any]
        do {
            values = try FileManager.default.attributesOfItem(atPath: absolutePath)
        } catch let error as CocoaError {
            return Self.outcome(forCocoaError: error)
        } catch {
            return .unavailable
        }

        let type = values[.type] as? FileAttributeType
        let isDirectory = type == .typeDirectory
        let size = (values[.size] as? NSNumber)?.int64Value
        return .found(PathMetadata(
            name: (absolutePath as NSString).lastPathComponent,

            kind: isDirectory ? .folder : .file,
            sizeBytes: isDirectory ? nil : size,
            modified: values[.modificationDate] as? Date))
    }

    private static func outcome(forCocoaError error: CocoaError) -> MetadataOutcome {
        if error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile { return .notFound }
        return .unavailable
    }
}

extension NASSearchProvider: PathMetadataProviding {

    public func metadata(canonicalRelativePath: String) async -> MetadataOutcome {

        guard ready else { return .unavailable }

        let target = "/" + canonicalRelativePath
        let segments = target.split(separator: "/", omittingEmptySubsequences: true)
        guard let name = segments.last else { return .notFound }

        let parent = segments.count > 1
            ? "/" + segments.dropLast().joined(separator: "/")
            : "/"

        let rows: [[String: Any]]
        do {
            let reply = try await bridge.command("list", sourceID: source.id, fields: ["path": parent])
            rows = (reply["files"] as? [[String: Any]]) ?? []
        } catch let error as FlashFindError {
            return Self.outcome(forCoreKind: error.errorDescription)
        } catch {
            return .unavailable
        }

        let wanted = String(name).precomposedStringWithCanonicalMapping
        for row in rows {
            guard let rowName = row["name"] as? String,
                  row["sourceID"] as? String == source.id else { continue }
            guard rowName.precomposedStringWithCanonicalMapping == wanted else { continue }
            let rowKind: FileKind = row["fileType"] as? String == "folder" ? .folder : .file
            return .found(PathMetadata(
                name: rowName,
                kind: rowKind,
                sizeBytes: rowKind == .folder ? nil : (row["size"] as? NSNumber)?.int64Value,
                modified: Self.modifiedDate(in: row)))
        }

        return .notFound
    }

    private static func modifiedDate(in row: [String: Any]) -> Date? {
        guard let raw = row["modifiedDate"] as? String else { return nil }

        return DeviceTimestamp.parse(raw)
    }

    private static func outcome(forCoreKind kind: String?) -> MetadataOutcome {
        switch kind {
        case "NeedsAuth", "SessionExpired", "AuthenticationFailed", "AccountDisabled",
             "PasswordLifecycle", "NeedsOTP", "OTPRejected":
            return .needsAuth
        case "PathMissing", "PermissionDenied", "ScopeDenied", "ScopeUnavailable":
            return .notFound
        default:
            return .unavailable
        }
    }
}
