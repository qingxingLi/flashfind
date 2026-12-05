import Foundation

public struct HTTPFailure: LocalizedError {
    public let status: Int
    public let code: String?
    public init(status: Int, code: String? = nil) { self.status = status; self.code = code }
    public var errorDescription: String? {
        switch status {
        case 401: return "NAS 账号或密码无效，或登录已过期"
        case 403: return "当前账号无权访问该目录"
        case 409: return "索引或权限已更新，请重新同步"
        case 429: return "登录尝试过多，请稍后再试"
        case 503 where code == "setup_required": return "NAS 索引服务尚未初始化，请先在管理页面完成初始化"
        case 503: return "暂时无法验证 NAS 文件权限，请检查 SMB 服务后重试"
        default: return "服务器返回 HTTP \(status)"
        }
    }
}

public enum SecureStorage {
    public static func save(_ value: String, account: String,
                            identity: CredentialIdentity? = nil,
                            reason: String = "未标注") throws {
        try CredentialStore.save(value, account: account, identity: identity, reason: reason)
    }
    public static func read(account: String, identity: CredentialIdentity? = nil,
                            allowInteraction: Bool = false) -> String? {
        CredentialStore.read(account: account, identity: identity, allowInteraction: allowInteraction)
    }
    @discardableResult
    public static func delete(account: String, reason: String = "未标注") -> Bool {
        CredentialStore.delete(account: account, reason: reason)
    }
}
