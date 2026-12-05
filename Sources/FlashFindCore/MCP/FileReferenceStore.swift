import Foundation
import CSQLite

public struct FileReference: Equatable, Sendable {

    public let fileID: FileID
    public let sourceID: String

    public let canonicalRelativePath: String

    public init(fileID: FileID, sourceID: String, canonicalRelativePath: String) {
        self.fileID = fileID
        self.sourceID = sourceID
        self.canonicalRelativePath = canonicalRelativePath
    }
}

public enum FileReferenceStoreError: Error, Equatable, Sendable {

    case unsafePath

    case identityMismatch

    case corruptRow

    case conflictingMapping

    case storage(String)
}

public final class FileReferenceStore: Sendable {

    public static let tableName = "file_reference"

    public static let schemaSQL = """
        CREATE TABLE IF NOT EXISTS file_reference(
            file_id TEXT PRIMARY KEY,
            source_id TEXT NOT NULL,
            canonical_relative_path TEXT NOT NULL,
            UNIQUE(source_id, canonical_relative_path)
        );
        """

    private struct State {
        var handle: OpaquePointer?
        var insert: OpaquePointer?
        var select: OpaquePointer?
        var count: OpaquePointer?
    }
    private let db: SerialQueueBox<State>

    public let url: URL

    public init(url: URL) throws {
        self.url = url
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory,
                                                withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])

        guard chmod(directory.path, 0o700) == 0 else {
            throw FileReferenceStoreError.storage("could not restrict the reference store directory")
        }
        var handle: OpaquePointer?
        guard sqlite3_open_v2(url.path, &handle,
                              SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX,
                              nil) == SQLITE_OK, let handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "unable to open the reference store"
            sqlite3_close(handle)
            throw FileReferenceStoreError.storage(message)
        }
        sqlite3_busy_timeout(handle, 5000)

        db = SerialQueueBox(State(handle: handle, insert: nil, select: nil, count: nil),
                            label: "com.flashfind.mcp.file-reference-store")
        do {
            try db.sync { state in
                try Self.exec(&state, "PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL;")
                try Self.exec(&state, Self.schemaSQL)
                state.insert = try Self.prepare(&state, """
                    INSERT INTO file_reference(file_id, source_id, canonical_relative_path)
                    VALUES(?,?,?)
                    """)
                state.select = try Self.prepare(&state, """
                    SELECT source_id, canonical_relative_path FROM file_reference WHERE file_id=?
                    """)
                state.count = try Self.prepare(&state, "SELECT COUNT(*) FROM file_reference")
            }

            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            close()
            throw error
        }
    }

    deinit { close() }

    public func close() {
        db.sync { state in
            if let statement = state.insert { sqlite3_finalize(statement) }
            if let statement = state.select { sqlite3_finalize(statement) }
            if let statement = state.count { sqlite3_finalize(statement) }
            state.insert = nil
            state.select = nil
            state.count = nil
            if let handle = state.handle { sqlite3_close(handle) }
            state.handle = nil
        }
    }

    public func register(_ reference: FileReference) throws {
        try db.sync { state in try Self.insert(&state, reference) }
    }

    public func registerAll(_ references: [FileReference]) throws {
        try db.sync { state in
            guard !references.isEmpty else { return }
            try Self.exec(&state, "BEGIN IMMEDIATE")
            do {
                for reference in references { try Self.insert(&state, reference) }
                try Self.exec(&state, "COMMIT")
            } catch {
                try? Self.exec(&state, "ROLLBACK")
                throw error
            }
        }
    }

    public func lookup(_ fileID: FileID) throws -> FileReference? {
        try db.sync { state in try Self.readRow(&state, fileID, validate: true) }
    }

    private static func readRow(_ state: inout State, _ fileID: FileID,
                                validate: Bool) throws -> FileReference? {
        guard let statement = state.select else { throw FileReferenceStoreError.storage("store is closed") }
        sqlite3_reset(statement)
        sqlite3_clear_bindings(statement)
        bind(statement, 1, fileID.value)
        let rc = sqlite3_step(statement)
        if rc == SQLITE_DONE { return nil }
        guard rc == SQLITE_ROW else { throw error(state) }
        guard let sourceText = sqlite3_column_text(statement, 0),
              let pathText = sqlite3_column_text(statement, 1) else {
            throw FileReferenceStoreError.corruptRow
        }
        let reference = FileReference(fileID: fileID,
                                      sourceID: String(cString: sourceText),
                                      canonicalRelativePath: String(cString: pathText))
        if validate {
            do {
                try Self.validate(reference)
            } catch {
                throw FileReferenceStoreError.corruptRow
            }
        }
        return reference
    }

    public func count() throws -> Int {
        try db.sync { state in
            guard let statement = state.count else { throw Self.error(state) }
            sqlite3_reset(statement)
            guard sqlite3_step(statement) == SQLITE_ROW else { throw Self.error(state) }
            let value = Int(sqlite3_column_int64(statement, 0))
            sqlite3_reset(statement)
            return value
        }
    }

    static func validate(_ reference: FileReference) throws {
        guard RelativePath.isSafe(reference.canonicalRelativePath) else {
            throw FileReferenceStoreError.unsafePath
        }

        guard let derived = try? FileID.make(sourceID: reference.sourceID,
                                             canonicalRelativePath: reference.canonicalRelativePath),
              derived == reference.fileID else {
            throw FileReferenceStoreError.identityMismatch
        }
    }

    private static func insert(_ state: inout State, _ reference: FileReference) throws {
        try Self.validate(reference)
        guard let statement = state.insert else { throw FileReferenceStoreError.storage("store is closed") }
        sqlite3_reset(statement)
        sqlite3_clear_bindings(statement)
        bind(statement, 1, reference.fileID.value)
        bind(statement, 2, reference.sourceID)
        bind(statement, 3, reference.canonicalRelativePath)
        let rc = sqlite3_step(statement)
        if rc == SQLITE_DONE { return }
        guard rc == SQLITE_CONSTRAINT else { throw error(state) }
        try resolveConflict(&state, reference)
    }

    private static func resolveConflict(_ state: inout State, _ reference: FileReference) throws {
        guard let existing = try readRow(&state, reference.fileID, validate: false) else {

            throw FileReferenceStoreError.conflictingMapping
        }
        let sameSource = existing.sourceID == reference.sourceID
        let samePath = (try? FileID.make(sourceID: existing.sourceID,
                                        canonicalRelativePath: existing.canonicalRelativePath)) == reference.fileID
        guard sameSource, samePath else {
            throw FileReferenceStoreError.conflictingMapping
        }
    }

    private static func bind(_ statement: OpaquePointer, _ index: Int32, _ value: String) {

        sqlite3_bind_text(statement, index, value, -1, SQLiteTransient.destructor)
    }

    private static func prepare(_ state: inout State, _ sql: String) throws -> OpaquePointer {
        guard let handle = state.handle else { throw FileReferenceStoreError.storage("store is closed") }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw error(state)
        }
        return statement
    }

    private static func exec(_ state: inout State, _ sql: String) throws {
        guard let handle = state.handle else { throw FileReferenceStoreError.storage("store is closed") }
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw error(state) }
    }

    private static func error(_ state: State) -> FileReferenceStoreError {
        .storage(state.handle.map { String(cString: sqlite3_errmsg($0)) } ?? "store is closed")
    }
}

public enum FileReferenceStorePath {

    public static let directoryName = "FlashFind2"
    public static let fileName = "ai-file-reference.sqlite"

    public static func standard(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent("Library/Application Support", isDirectory: true)
            .appendingPathComponent(directoryName, isDirectory: true)
            .appendingPathComponent(fileName)
    }
}
