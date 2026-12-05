import Foundation

public final class FileSecretStore: SecretStore, Sendable {

    private let directory: URL
    private struct State {
        var cached: LoadResult?
        var migrated: Set<String> = []
    }
    private let state = LockedBox(State())

    public init(directory: URL? = nil) {
        self.directory = directory ?? Self.defaultDirectory
    }

    public static var defaultDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/FlashFind2", isDirectory: true)
    }

    public var fileURL: URL { directory.appendingPathComponent("credentials.json") }


    public func save(_ value: String, account: String) throws {
        guard !account.isEmpty else { throw CredentialStoreError.invalidAccount }
        try state.update { state in
            switch loaded(&state) {
            case .records(var records):
                records[account] = value
                try persist(records, migrated: state.migrated, into: &state)
            case let .problem(problem):
                throw CredentialStoreError.storeUnreadable(problem)
            }
        }
    }

    public func read(account: String) -> String? {
        state.update { state in
            guard case let .records(records) = loaded(&state) else { return nil }
            return nonEmpty(records[account])
        }
    }

    @discardableResult
    public func delete(account: String) -> Bool {
        state.update { state in
        switch loaded(&state) {
        case .records(var records):
            guard records.removeValue(forKey: account) != nil else { return true }
            var migrated = state.migrated
            migrated.remove(account)
            do {
                try persist(records, migrated: migrated, into: &state)
                return true
            } catch {
                return false
            }
        case .problem:
            return false
        }
        }
    }

    public func allAccounts() -> [String] {
        state.update { state in
            guard case let .records(records) = loaded(&state) else { return [] }
            return Array(records.keys).sorted()
        }
    }

    public var unreadableReason: CredentialStoreProblem? {
        state.update { state in
            if case let .problem(problem) = loaded(&state) { return problem }
            return nil
        }
    }

    public func auditableAccounts() -> [String]? { allAccounts() }

    public func existsForAudit(_ account: String) -> Bool? {
        state.update { state in
            guard case let .records(records) = loaded(&state) else { return nil }
            return records[account] != nil
        }
    }


    public var pendingVerification: Set<String> {
        state.update { state in
            _ = loaded(&state)
            return state.migrated
        }
    }

    public func markMigrated(_ account: String) {
        state.update { state in
            guard case let .records(records) = loaded(&state) else { return }
            var migrated = state.migrated
            migrated.insert(account)
            try? persist(records, migrated: migrated, into: &state)
        }
    }

    @discardableResult
    public func dropPlaintextAfterVerification(_ account: String) -> Bool {
        state.update { state in
            guard case .records(var records) = loaded(&state) else { return false }
            records.removeValue(forKey: account)
            var migrated = state.migrated
            migrated.remove(account)
            do {
                try persist(records, migrated: migrated, into: &state)
                return true
            } catch {
                return false
            }
        }
    }

    public func plaintext(_ account: String) -> String? {
        state.update { state in
            guard case let .records(records) = loaded(&state) else { return nil }
            return nonEmpty(records[account])
        }
    }

    public func removeStorageFile() throws {
        try state.update { state in
            state.cached = .records([:])
            state.migrated = []
            guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
            try FileManager.default.removeItem(at: fileURL)
        }
    }


    private enum LoadResult {
        case records([String: String])
        case problem(CredentialStoreProblem)
    }

    private struct Document: Codable {
        var version: Int
        var records: [String: String]
        var migrated: [String]?
    }

    private static let currentVersion = 1

    private func loaded(_ state: inout State) -> LoadResult {
        if let cached = state.cached { return cached }
        let result: LoadResult
        if !FileManager.default.fileExists(atPath: fileURL.path) {
            result = .records([:])
        } else {
            do {
                let data = try Data(contentsOf: fileURL)
                let document = try JSONDecoder().decode(Document.self, from: data)
                state.migrated = Set(document.migrated ?? [])
                result = document.version > Self.currentVersion
                    ? .problem(.newerVersion(document.version))
                    : .records(document.records)
            } catch is DecodingError {
                result = .problem(.undecodable)
            } catch {
                result = .problem(.unreadable)
            }
        }
        state.cached = result
        return result
    }

    private func persist(_ records: [String: String], migrated: Set<String>, into state: inout State) throws {
        let manager = FileManager.default
        if !manager.fileExists(atPath: directory.path) {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true,
                                        attributes: [.posixPermissions: 0o700])
        }
        try? manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)

        let document = Document(version: Self.currentVersion, records: records,
                                migrated: migrated.isEmpty ? nil : migrated.sorted())
        let data = try JSONEncoder().encode(document)
        let temporary = directory.appendingPathComponent("credentials.json.tmp")
        try? manager.removeItem(at: temporary)
        guard manager.createFile(atPath: temporary.path, contents: data,
                                 attributes: [.posixPermissions: 0o600]) else {
            throw CredentialStoreError.writeFailed
        }
        try? manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temporary.path)
        do {
            if manager.fileExists(atPath: fileURL.path) {
                _ = try manager.replaceItemAt(fileURL, withItemAt: temporary,
                                              backupItemName: nil,
                                              options: .usingNewMetadataOnly)
            } else {
                try manager.moveItem(at: temporary, to: fileURL)
            }
        } catch {
            throw CredentialStoreError.writeFailed
        }
        try? manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)

        state.cached = .records(records)
        state.migrated = migrated
    }

    private func nonEmpty(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        return value
    }
}
