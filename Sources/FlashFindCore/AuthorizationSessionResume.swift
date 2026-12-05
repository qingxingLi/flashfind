import Foundation

public enum AuthorizationSessionResume {

    public static func shouldResume(hasAuthorizeCode: Bool,
                                    pendingEndpoint: (host: String, port: Int)?,
                                    host: String, port: Int) -> Bool {
        guard hasAuthorizeCode, let pending = pendingEndpoint else { return false }
        return pending.host == host && pending.port == port
    }
}
