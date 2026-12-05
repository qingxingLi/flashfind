import Foundation

/// NAS 来源配置的落盘位置。主机、账号、记住密码开关都在 `ff2.nasSources.v1` 里，
/// 密码本身走 `CredentialStore`，不在这个 key 中。
public enum NASSourcePersistence {
    public static let storageKey = "ff2.nasSources.v1"
    public static let prefix = "ff2.nasSources."
}
