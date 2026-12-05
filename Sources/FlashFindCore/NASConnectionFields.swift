import Foundation

public enum BasePathField {
    public static func parse(_ text: String) -> String? {
        var body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if body.isEmpty { return nil }
        if let range = body.range(of: "://") {
            body = String(body[range.upperBound...])
            if let slash = body.firstIndex(of: "/") { body = String(body[slash...]) } else { return nil }
        }
        if let cut = body.firstIndex(where: { $0 == "?" || $0 == "#" }) { body = String(body[..<cut]) }
        let segments = body
            .split(separator: "/", omittingEmptySubsequences: true)
            .map(String.init)
            .filter { $0 != "." && $0 != ".." }
        guard !segments.isEmpty else { return nil }
        return "/" + segments.joined(separator: "/")
    }

    public static func text(for path: String?) -> String { parse(path ?? "") ?? "" }
}

public enum PortField {
    public static func parse(_ text: String) -> Int? {
        let digits = text.filter { $0.isNumber }
        guard let value = Int(digits), (1...65535).contains(value) else { return nil }
        return value
    }

    public static func text(for port: Int) -> String {
        (1...65535).contains(port) ? String(port) : ""
    }
}

public enum ConnectButtonState {
    public static func canConnect(busy: Bool, host: String, hasPort: Bool,
                                  username: String, hasTypedPassword: Bool,
                                  hasStoredPassword: Bool,
                                  requiresCredential: Bool = true) -> Bool {
        if busy { return false }
        if host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !hasPort { return false }
        guard requiresCredential else { return true }
        if username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return false }
        return hasTypedPassword || hasStoredPassword
    }

    public static func disabledReason(busy: Bool, host: String, hasPort: Bool,
                                       username: String, hasTypedPassword: Bool,
                                       hasStoredPassword: Bool,
                                       requiresCredential: Bool = true) -> String? {
        if busy { return nil }
        if host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "请填写 NAS 地址" }
        if !hasPort { return "请填写端口（也可以直接写进地址，像 192.0.2.96:5001）。闪寻不做自动探测——自签名证书的 NAS 在探测阶段就会被误判为不可用。" }
        guard requiresCredential else { return nil }
        if username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "请填写 NAS 账号" }
        if !hasTypedPassword && !hasStoredPassword { return "请输入密码" }
        return nil
    }
}

public enum PlainHTTPRetryOffer {

    public static func shouldOffer(allowsPlainHTTPChoice: Bool, usesPlainHTTP: Bool,
                                   coreApiCode: Int?, isCoreFailure: Bool) -> Bool {
        guard allowsPlainHTTPChoice, !usesPlainHTTP, isCoreFailure else { return false }
        return coreApiCode == nil
    }

    public static func message(reason: String) -> String {
        "\(reason)\n\n连不上的原因很可能在协议上：不少 NAS 的 WebDAV / 管理口只提供明文 HTTP。"
            + "闪寻不会替你自动换成不加密的连接——要试的话，点下面的按钮，它会打开「使用明文 HTTP」再重连一次。"
    }
}
