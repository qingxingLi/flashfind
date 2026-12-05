import Foundation

public struct NASLocator: Sendable {
    public let sourceID: String
    public let host: String
    public let shares: Set<String>
    public let scopePrefixes: [String]
    public let preferredSMBUser: String?
    public var exposesSMBShares: Bool = true
    public var smbSharesFromDevice: Bool = false
    public static let empty = NASLocator(sourceID: "", host: "", shares: [], scopePrefixes: [], preferredSMBUser: nil)

    public func owningRoot(path: String) -> String? {
        for prefix in scopePrefixes {
            if prefix == "/" { return "/" }
            let root = String(prefix.dropLast())
            let a = root.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            let b = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            if b.count >= a.count && zip(a, b).allSatisfy({ $0 == $1 }) { return root }
        }
        return nil
    }

    public func owningShare(root: String) -> String? {
        if root == "/" { return nil }
        let share = String(root.dropFirst())
        return shares.contains(share) ? share : nil
    }

    public func contains(path: String?) -> Bool {
        guard let path else { return false }
        return owningRoot(path: path) != nil
    }
}
