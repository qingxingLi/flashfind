import Foundation

public final class NASDiagnosticsController {
    public var stateDirectory: (() -> URL?)?
    public var acceptanceDirectory: (() -> URL?)?
    public private(set) var eventSequence = 0
    public var acceptedEvents: Set<String> = ["batch", "sourceState", "terminal", "searchReturned", "controlAck"]
    private let sessionID = UUID().uuidString
    private let now: () -> Date
    private let uptime: () -> TimeInterval

    public init(now: @escaping () -> Date = Date.init,
                uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.now = now
        self.uptime = uptime
    }

    public func recordProviderEvent(_ event: ProviderEvent) {
        eventSequence += 1
        let row: [String: Any] = ["sequence": eventSequence, "monotonicSeconds": uptime(),
                                  "queryID": event.queryID.uuidString, "sourceID": event.sourceID,
                                  "state": event.state.rawValue, "batchCount": event.results.count,
                                  "isTerminal": event.isTerminal,
                                  "resultsIncomplete": event.resultsIncomplete,
                                  "isMetadataUpdate": event.isMetadataUpdate,
                                  "reportedTotal": event.reportedTotal as Any? ?? NSNull(),
                                  "cleanupState": event.cleanupState as Any? ?? NSNull()]
        appendAcceptance(row, file: "provider-events")
    }

    public func recordProtocolEvent(_ m: [String: Any]) {
        guard let event = m["event"] as? String,
              acceptedEvents.contains(event) else { return }
        var row: [String: Any] = ["monotonicSeconds": uptime(), "event": event,
                                  "batchCount": (m["files"] as? [Any])?.count ?? 0]
        for key in ["sourceID", "queryID", "resultState", "cleanupState", "reportedTotal",
                    "publishedCount", "isComplete", "state"] {
            if let value = m[key] { row[key] = value }
        }
        appendAcceptance(row, file: "protocol-summary")
    }

    public func recordSearchFailureTrace(_ m: [String: Any]) {
        guard let event = m["event"] as? String, acceptedEvents.contains(event) else { return }
        let state = (m["resultState"] as? String) ?? (m["state"] as? String) ?? ""
        if state == "completed" || state == "searching" || state == "starting" || state == "polling" {
            let leaked = (m["cleanupState"] as? String) == "pending"
                || ((m["pendingAfter"] as? [String: Any])?["remaining"] as? Int ?? 0) > 0
            if !leaked { return }
        }
        if state == "disconnected" { return }
        guard let directory = diagnosticsDirectory() else { return }
        var row: [String: Any] = ["at": ISO8601DateFormatter().string(from: now()),
                                  "event": m["event"] as? String ?? "terminal"]
        for key in ["sourceID", "resultState", "state", "cleanupState", "reportedTotal",
                    "publishedCount", "fetchedCount", "unparsedCount", "duplicateCount", "isComplete",
                    "pendingBefore", "pendingAfter"] {
            if let value = m[key] { row[key] = value }
        }
        let error = m["error"] as? [String: Any]
        if let kind = error?["kind"] { row["errorKind"] = kind }
        if let api = error?["api"] as? String, !api.isEmpty { row["errorApi"] = api }
        if let method = error?["method"] as? String, !method.isEmpty { row["errorMethod"] = method }
        if let code = error?["apiCode"] { row["apiCode"] = code }
        if let http = error?["httpStatus"] { row["httpStatus"] = http }
        if let detail = error?["detail"] { row["errorDetail"] = detail }
        write(row, to: directory.appendingPathComponent("nas-search-events.jsonl"), rotateAbove: 512 * 1024)
    }

    public func append(_ row: [String: Any]) {
        guard let directory = diagnosticsDirectory() else { return }
        write(row, to: directory.appendingPathComponent("nas-search-events.jsonl"), rotateAbove: nil)
    }

    private func diagnosticsDirectory() -> URL? {
        guard let base = stateDirectory?() else { return nil }
        let directory = base.deletingLastPathComponent().appendingPathComponent("diagnostics")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        return directory
    }


    private func appendAcceptance(_ row: [String: Any], file prefix: String) {
        guard let directory = acceptanceDirectory?() else { return }
        write(row, to: directory.appendingPathComponent("\(prefix)-\(sessionID).jsonl"), rotateAbove: nil)
    }

    private func write(_ row: [String: Any], to destination: URL, rotateAbove: Int?) {
        if let rotateAbove,
           let size = try? FileManager.default.attributesOfItem(atPath: destination.path)[.size] as? Int,
           size > rotateAbove {
            try? FileManager.default.removeItem(at: destination)
        }
        guard let line = try? JSONSerialization.data(withJSONObject: row) else { return }
        if !FileManager.default.fileExists(atPath: destination.path) {
            _ = FileManager.default.createFile(atPath: destination.path, contents: nil,
                                               attributes: [.posixPermissions: 0o600])
        }
        if let handle = try? FileHandle(forWritingTo: destination) {
            _ = try? handle.seekToEnd(); try? handle.write(contentsOf: line + Data([10])); try? handle.close()
        }
    }
}
