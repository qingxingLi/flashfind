import AppKit
import CoreGraphics
import QuartzCore

@MainActor
enum DragFrameTrace {

    static let enabled: Bool = ProcessInfo.processInfo.environment["FF2_DRAG_TRACE"] == "1"
    private static let sampleCG: Bool = ProcessInfo.processInfo.environment["FF2_DRAG_TRACE_CG"] == "1"

    private static var lines: [String] = []
    private static var epoch: CFTimeInterval?
    private static var moveCount = 0

    private static let logURL: URL = {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/FlashFind2", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("drag-trace.log")
    }()

    static func record(_ event: String,
                       field: CGPoint? = nil,
                       results: CGPoint? = nil,
                       note: String = "") {
        guard enabled else { return }
        let now = CACurrentMediaTime()
        if epoch == nil { epoch = now }
        let ms = (now - (epoch ?? now)) * 1000
        var line = String(format: "%.3f %@", ms, event)
        if let f = field { line += String(format: " F=%.1f,%.1f", f.x, f.y) }
        if let r = results { line += String(format: " R=%.1f,%.1f", r.x, r.y) }
        if let f = field, let r = results {
            line += String(format: " D=%.1f,%.1f", r.x - f.x, r.y - f.y)
        }
        if !note.isEmpty { line += " " + note }
        if lines.isEmpty {
            lines.append("# 1.1.69 | t_ms EVENT | F/R=AppKit原点 D=R-F | CG=WindowServer真实屏幕位置")
        }
        lines.append(line)
        if event.hasPrefix("FIELD_DID_MOVE") { moveCount += 1 }
    }

    static func sampleWindowServer(fieldNumber: Int, resultsNumber: Int) {
        guard enabled, sampleCG, moveCount > 0, moveCount % 10 == 0 else { return }
        guard let f = screenOrigin(windowNumber: fieldNumber),
              let r = screenOrigin(windowNumber: resultsNumber) else { return }
        lines.append(String(format: "CG F=%.1f,%.1f R=%.1f,%.1f D=%.1f,%.1f",
                            f.x, f.y, r.x, r.y, r.x - f.x, r.y - f.y))
    }

    private static func screenOrigin(windowNumber: Int) -> CGPoint? {
        guard let list = CGWindowListCopyWindowInfo([.optionIncludingWindow],
                                                   CGWindowID(windowNumber)) as? [[String: Any]],
              let entry = list.first,
              let bounds = entry[kCGWindowBounds as String] as? [String: Any] else { return nil }
        func number(_ key: String) -> Double? {
            guard let v = bounds[key] else { return nil }
            if let n = v as? NSNumber { return n.doubleValue }
            return v as? Double
        }
        guard let x = number("X"), let y = number("Y") else { return nil }
        return CGPoint(x: x, y: y)
    }

    static func flush() {
        guard enabled, !lines.isEmpty else { return }
        let text = lines.joined(separator: "\n") + "\n---\n"
        lines.removeAll()
        guard let data = text.data(using: .utf8) else { return }
        if FileManager.default.fileExists(atPath: logURL.path),
           let handle = try? FileHandle(forWritingTo: logURL) {
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
            try? handle.close()
        } else {
            try? data.write(to: logURL)
        }
    }
}
