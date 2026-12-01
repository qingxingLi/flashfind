import Foundation

/// 凭据 account 键的**唯一出处**。
///
/// 以前同一件事有三处各写一遍（`nas-source:<id>`、`nas:<id>:<指纹>`、`<地址>|<账号>`），
/// 改键规则只能靠人记住要改三处。这里收敛之后，换规则只改本文件。
public enum CredentialAccount {

    /// NAS 来源的凭据键。身份要素不含地址——来源换了地址仍指向同一条来源记录。
    public static func source(_ id: String) -> String { "nas-source:" + id }

    /// 三个前缀，供审计脱敏与日志识别。
    public static let sourcePrefix = "nas-source:"
    public static let profilePrefix = "nas:"
}
