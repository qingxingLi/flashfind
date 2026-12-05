import Foundation

@MainActor public enum NASAutoReconnect {
    public struct Credential: Sendable {
        public let account: String
        public let password: String
        public let otp: String?
        public init(account: String, password: String, otp: String? = nil) {
            self.account = account; self.password = password; self.otp = otp
        }
        public var isUsable: Bool { !account.isEmpty && !password.isEmpty }
    }

    public static func recover(
        _ provider: NASSearchProvider,
        credential: () -> Credential?,
        log: ((String) -> Void)? = nil
    ) async -> Bool {
        let scopes = provider.config.scopes
        guard !scopes.isEmpty else {
            log?("跳过自动重连：这台 NAS 从未选定搜索位置，无从恢复")
            return false
        }
        guard let credential = credential(), credential.isUsable else {
            log?("跳过自动重连：本机没有这台 NAS 的可用凭据")
            return false
        }
        do {
            let response = try await provider.discover()
            if let event = response["event"] as? String, event == "trustState" {
                log?("自动重连中止：设备要求确认证书指纹，需用户手动连接")
                return false
            }
            try await provider.login(account: credential.account, password: credential.password, otp: credential.otp)
            let ready = try await provider.selectScopes(scopes)
            log?(ready ? "自动重连成功：范围已重新绑定 \(scopes.joined(separator: ", "))"
                       : "自动重连失败：核心未确认搜索范围")
            return ready
        } catch {
            log?("自动重连失败：\(error.localizedDescription)")
            return false
        }
    }
}
