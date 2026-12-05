import Foundation

public enum CredentialAccount {

    public static func source(_ id: String) -> String { "nas-source:" + id }

    public static let sourcePrefix = "nas-source:"
    public static let profilePrefix = "nas:"
}
