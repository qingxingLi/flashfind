import Foundation

public enum MCPOwner {

    public static let maxSessionIDBytes = 64

    static let digestPrefix = "h:"

    static let digestCharacters = 64

    public static var maxDigestSessionIDBytes: Int { digestPrefix.count + digestCharacters }

    public static func owner(requestID: String) -> SearchOwner {
        .mcp(sessionID: sessionID(for: requestID))
    }

    static func sessionID(for requestID: String) -> String {
        if isUsable(requestID) { return requestID }
        return digestPrefix + DigestHex.prefix(Data(requestID.utf8), characters: digestCharacters)
    }

    static func isUsable(_ requestID: String) -> Bool {
        guard (1...maxSessionIDBytes).contains(requestID.utf8.count) else { return false }
        return requestID.utf8.allSatisfy { byte in
            byte > 0x20 && byte < 0x7F && byte != UInt8(ascii: "/")
        }
    }
}
