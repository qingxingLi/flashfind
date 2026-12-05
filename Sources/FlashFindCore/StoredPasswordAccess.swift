import Foundation

public enum StoredPasswordAccess {

    public static func shouldReadStoredPassword(typedPasswordIsEmpty: Bool,
                                                rememberPassword: Bool,
                                                identityChanged: Bool) -> Bool {
        typedPasswordIsEmpty && rememberPassword && !identityChanged
    }

    public static func canRequestStoredPassword(rememberPassword: Bool,
                                                identityChanged: Bool) -> Bool {
        rememberPassword && !identityChanged
    }
}
