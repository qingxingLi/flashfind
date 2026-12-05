import Foundation
import CSQLite

public enum HistoryAction: String, Equatable, Sendable, CaseIterable {
    case located
    case metadata
}

public struct AccessEvent: Equatable, Sendable {

    public let sessionID: String

    public let agentID: String
    public let fileID: FileID
    public let sourceID: String
    public let action: HistoryAction

    public let timestamp: Date

    public let lastKnownRelativePath: String

    public init(sessionID: String,
                agentID: String,
                fileID: FileID,
                sourceID: String,
                action: HistoryAction,
                timestamp: Date,
                lastKnownRelativePath: String) {
        self.sessionID = sessionID
        self.agentID = agentID
        self.fileID = fileID
        self.sourceID = sourceID
        self.action = action
        self.timestamp = timestamp
        self.lastKnownRelativePath = lastKnownRelativePath
    }
}

public enum HistoryStorePath {

    public static let fileName = "ai-history.sqlite"

    public static func standard(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent("Library/Application Support", isDirectory: true)
            .appendingPathComponent(FileReferenceStorePath.directoryName, isDirectory: true)
            .appendingPathComponent(fileName)
    }
}

public enum HistoryStoreError: Error, Equatable, Sendable {

    case unsafePath

    case corruptRow

    case storage(String)
}

public final class HistoryStore: Sendable {

    public static let tableName = "access_event"

    public static let schemaSQL = """
        CREATE TABLE IF NOT EXISTS access_event(
            id INTEGER PRIMARY KEY,
            session_id TEXT NOT NULL,
            agent_id TEXT NOT NULL,
            file_id TEXT NOT NULL,
            source_id TEXT NOT NULL,
            action TEXT NOT NULL,
            timestamp REAL NOT NULL,
            last_known_relative_path TEXT NOT NULL
        );
        CREATE INDEX IF NOT EXISTS access_event_recent ON access_event(timestamp DESC);
        CREATE INDEX IF NOT EXISTS access_event_by_file ON access_event(file_id, timestamp DESC);
        CREATE INDEX IF NOT EXISTS access_event_session ON access_event(session_id, timestamp DESC);
        CREATE UNIQUE INDEX IF NOT EXISTS access_event_located_once
            ON access_event(session_id, file_id) WHERE action='located';
        """

    public static let retentionDays = 90

    public static let maxEvents = 20_000

    private struct State {
        var handle: OpaquePointer?
        var insertStatement: OpaquePointer?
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
            throw HistoryStoreError.storage("could not restrict the history store directory")
        }
        var handle: OpaquePointer?
        guard sqlite3_open_v2(url.path, &handle,
                              SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX,
                              nil) == SQLITE_OK, let handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "unable to open the history store"
            sqlite3_close(handle)
            throw HistoryStoreError.storage(message)
        }
        sqlite3_busy_timeout(handle, 5000)
        db = SerialQueueBox(State(handle: handle, insertStatement: nil),
                            label: "com.flashfind.mcp.history-store")
        do {
            try db.sync { state in
                try Self.exec(&state, "PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL;")
                try Self.exec(&state, Self.schemaSQL)
                state.insertStatement = try Self.prepare(&state, """
                    INSERT INTO access_event(session_id, agent_id, file_id, source_id,
                                             action, timestamp, last_known_relative_path)
                    VALUES(?,?,?,?,?,?,?)
                    """)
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
            if let statement = state.insertStatement { sqlite3_finalize(statement) }
            state.insertStatement = nil
            if let handle = state.handle { sqlite3_close(handle) }
            state.handle = nil
        }
    }

    public func recordLocated(_ event: AccessEvent) throws {
        try db.sync { state in try Self.insert(&state, event, action: .located) }
    }

    public func recordLocatedAll(_ events: [AccessEvent]) throws {
        try db.sync { state in
            guard !events.isEmpty else { return }
            try Self.exec(&state, "BEGIN IMMEDIATE")
            do {
                for event in events { try Self.insert(&state, event, action: .located) }
                try Self.exec(&state, "COMMIT")
            } catch {
                try? Self.exec(&state, "ROLLBACK")
                throw error
            }
        }
    }

    public func recordMetadata(_ event: AccessEvent) throws {
        try db.sync { state in try Self.insert(&state, event, action: .metadata) }
    }

    private static func insert(_ state: inout State, _ event: AccessEvent, action: HistoryAction) throws {

        guard RelativePath.isSafe(event.lastKnownRelativePath) else {
            throw HistoryStoreError.unsafePath
        }
        guard let statement = state.insertStatement else {
            throw HistoryStoreError.storage("history store is closed")
        }

        sqlite3_reset(statement)
        sqlite3_clear_bindings(statement)
        Self.bind(statement, 1, event.sessionID)
        Self.bind(statement, 2, event.agentID)
        Self.bind(statement, 3, event.fileID.value)
        Self.bind(statement, 4, event.sourceID)
        Self.bind(statement, 5, action.rawValue)
        Self.bind(statement, 6, event.timestamp.timeIntervalSince1970)
        Self.bind(statement, 7, event.lastKnownRelativePath)

        let rc = sqlite3_step(statement)
        if rc == SQLITE_DONE { return }

        guard rc == SQLITE_CONSTRAINT, action == .located else { throw Self.error(state) }
    }

    private static func whereConditions(sourceIDs: [String]?, withinDays: Int?) -> [String] {
        var conditions: [String] = []
        if withinDays != nil { conditions.append("timestamp >= ?") }
        if let sourceIDs, !sourceIDs.isEmpty {
            conditions.append("source_id IN (\(Self.placeholders(sourceIDs.count)))")
        }
        return conditions
    }

    public func recent(limit: Int,
                       sourceIDs: [String]? = nil,
                       withinDays: Int? = nil,
                       now: Date = Date()) throws -> [AccessEvent] {

        try db.sync { state in
            let conditions = Self.whereConditions(sourceIDs: sourceIDs, withinDays: withinDays)
            var sql = """
                SELECT session_id, agent_id, file_id, source_id, action, timestamp,
                       last_known_relative_path
                FROM access_event
                """
            if !conditions.isEmpty { sql += " WHERE " + conditions.joined(separator: " AND ") }
            sql += " ORDER BY timestamp DESC, id DESC LIMIT ?"

            let statement = try Self.prepare(&state, sql)
            defer { sqlite3_finalize(statement) }

            var index: Int32 = 1
            Self.bindConditions(statement, startingAt: &index,
                                sourceIDs: sourceIDs, withinDays: withinDays, now: now)
            sqlite3_bind_int64(statement, index, Int64(limit))

            var events: [AccessEvent] = []
            while sqlite3_step(statement) == SQLITE_ROW {
                events.append(try Self.event(from: statement))
            }
            return events
        }
    }

    public func recentDistinct(limit: Int,
                               sourceIDs: [String]? = nil,
                               withinDays: Int? = nil,
                               now: Date = Date(),
                               offset: Int = 0) throws -> [AccessEvent] {
        try db.sync { state in
            let conditions = Self.whereConditions(sourceIDs: sourceIDs, withinDays: withinDays)
            let whereClause = conditions.isEmpty
                ? ""
                : " WHERE " + conditions.joined(separator: " AND ")

            let sql = """
                SELECT session_id, agent_id, file_id, source_id, action, timestamp,
                       last_known_relative_path
                FROM access_event
                \(conditions.isEmpty ? " WHERE " : whereClause + " AND ")id IN (
                    SELECT MAX(id) FROM access_event\(whereClause) GROUP BY file_id
                )
                ORDER BY timestamp DESC, id DESC
                LIMIT ? OFFSET ?
                """

            let statement = try Self.prepare(&state, sql)
            defer { sqlite3_finalize(statement) }

            var index: Int32 = 1
            Self.bindConditions(statement, startingAt: &index,
                                sourceIDs: sourceIDs, withinDays: withinDays, now: now)
            Self.bindConditions(statement, startingAt: &index,
                                sourceIDs: sourceIDs, withinDays: withinDays, now: now)
            sqlite3_bind_int64(statement, index, Int64(limit))
            index += 1
            sqlite3_bind_int64(statement, index, Int64(offset))

            var events: [AccessEvent] = []
            while sqlite3_step(statement) == SQLITE_ROW {
                events.append(try Self.event(from: statement))
            }
            return events
        }
    }

    public func count() throws -> Int {
        try db.sync { state in try Self.countHere(&state) }
    }

    public func clear() throws {
        try db.sync { state in try Self.exec(&state, "DELETE FROM access_event") }
    }

    @discardableResult
    public func prune(now: Date = Date()) throws -> Int {
        try db.sync { state in
            let before = try Self.countHere(&state)
            let cutoff = now.addingTimeInterval(-Double(Self.retentionDays) * 86_400)
            try Self.exec(&state, "DELETE FROM access_event WHERE timestamp < \(cutoff.timeIntervalSince1970)")

            try Self.exec(&state, """
                DELETE FROM access_event WHERE id NOT IN (
                    SELECT id FROM access_event ORDER BY timestamp DESC, id DESC
                    LIMIT \(Self.maxEvents)
                )
                """)
            return before - (try Self.countHere(&state))
        }
    }

    private static func placeholders(_ count: Int) -> String {
        Array(repeating: "?", count: count).joined(separator: ",")
    }

    private static func bindConditions(_ statement: OpaquePointer, startingAt index: inout Int32,
                                       sourceIDs: [String]?, withinDays: Int?, now: Date) {
        if let days = withinDays {
            let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
            sqlite3_bind_double(statement, index, cutoff.timeIntervalSince1970)
            index += 1
        }
        for id in sourceIDs ?? [] {
            Self.bind(statement, index, id)
            index += 1
        }
    }

    private static func countHere(_ state: inout State) throws -> Int {
        let statement = try Self.prepare(&state, "SELECT COUNT(*) FROM access_event")
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else { throw Self.error(state) }
        return Int(sqlite3_column_int64(statement, 0))
    }

    private static func event(from statement: OpaquePointer) throws -> AccessEvent {
        guard let fileID = FileID.parse(try requiredText(statement, 2)),
              let action = HistoryAction(rawValue: try requiredText(statement, 4)) else {
            throw HistoryStoreError.corruptRow
        }
        let relativePath = try requiredText(statement, 6)
        guard RelativePath.isSafe(relativePath) else { throw HistoryStoreError.corruptRow }
        return AccessEvent(sessionID: try requiredText(statement, 0),
                            agentID: try requiredText(statement, 1),
                            fileID: fileID,
                            sourceID: try requiredText(statement, 3),
                            action: action,
                            timestamp: Date(timeIntervalSince1970: sqlite3_column_double(statement, 5)),
                            lastKnownRelativePath: relativePath)
    }

    private static func requiredText(_ statement: OpaquePointer, _ index: Int32) throws -> String {
        guard sqlite3_column_type(statement, index) != SQLITE_NULL,
              let pointer = sqlite3_column_text(statement, index) else {
            throw HistoryStoreError.corruptRow
        }
        return String(cString: pointer)
    }

    private static func bind(_ statement: OpaquePointer, _ index: Int32, _ value: String) {
        sqlite3_bind_text(statement, index, value, -1, SQLiteTransient.destructor)
    }

    private static func bind(_ statement: OpaquePointer, _ index: Int32, _ value: Double) {
        sqlite3_bind_double(statement, index, value)
    }

    private static func prepare(_ state: inout State, _ sql: String) throws -> OpaquePointer {
        guard let handle = state.handle else { throw HistoryStoreError.storage("history store is closed") }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw Self.error(state)
        }
        return statement
    }

    private static func exec(_ state: inout State, _ sql: String) throws {
        guard let handle = state.handle else { throw HistoryStoreError.storage("history store is closed") }
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw error(state) }
    }

    private static func error(_ state: State) -> HistoryStoreError {
        .storage(state.handle.map { String(cString: sqlite3_errmsg($0)) } ?? "history store is closed")
    }
}
