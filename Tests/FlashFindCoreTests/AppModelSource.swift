import Foundation
import XCTest

enum AppModelSource {
    static func read(callerFilePath: String) throws -> String {
        stripComments(try joined(callerFilePath: callerFilePath))
    }

    static func readRaw(callerFilePath: String) throws -> String {
        try joined(callerFilePath: callerFilePath)
    }

    private static func joined(callerFilePath: String) throws -> String {
        let root = URL(fileURLWithPath: callerFilePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let dir = root.appendingPathComponent("Sources/FlashFind2App")
        var parts = [try String(contentsOf: dir.appendingPathComponent("AppModel.swift"),
                                encoding: .utf8)]
        let extras = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("AppModel+") && $0.pathExtension == "swift" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        for url in extras { parts.append(try String(contentsOf: url, encoding: .utf8)) }
        return parts.joined(separator: "\n")
    }

    private static func stripComments(_ source: String) -> String {
        source.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
    }
}
