import Foundation

public enum ConnectionFailureText {

    public static func describe(_ error: Error, host: String, port: Int) -> String {
        if let http = error as? HTTPFailure, http.status == 401 { return "账号或密码不正确" }
        if let url = error as? URLError {
            switch url.code {
            case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
                    .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid,
                    .clientCertificateRejected, .clientCertificateRequired:
                return "\(host):\(port) 无法验证证书。请确认 NAS 地址是否正确，然后按提示核对证书指纹。"
            case .cannotConnectToHost, .cannotFindHost:
                return "\(host):\(port) 连不上。请检查地址和端口，或确认这台 Mac 是否与 NAS 在同一网络。"
            case .timedOut:
                return "\(host):\(port) 响应超时。"
            default: break
            }
        }

        let text = error.localizedDescription

        if let flash = error as? FlashFindError {

            if let reason = flash.coreReason, !reason.isEmpty { return reason }
            switch flash {
            case let .message(message):
                return message
            case let .coreFailure(kind, _, apiCode):

                if let legacy = legacyWording(for: kind) { return legacy }
                return NASSearchFailureText.describe(kind: kind, apiCode: apiCode)
            case let .authorizationRequired(url, _, _, _):

                return "这台设备需要在浏览器里完成授权。请打开 \(url.absoluteString)，"
                    + "登录后把页面上显示的授权码填回闪寻。"
            }
        }

        let kinds = legacyKindPresent(in: text)
        if kinds.contains("AuthenticationFailed") { return "账号或密码不正确" }
        if kinds.contains("NeedsOTP") { return "此账号需要动态口令，请填写 OTP" }
        if kinds.contains("UnexpectedAdminIdentity") { return adminIdentityRejected }
        return text
    }

    private static let adminIdentityRejected =
        "这个 NAS 拒绝了管理员账号。当前版本允许使用管理员搜索，请更新后再试。"

    private static func legacyKindPresent(in text: String) -> Set<String> {
        Set(["AuthenticationFailed", "NeedsOTP", "OTPRejected", "UnexpectedAdminIdentity"]
            .filter { text.contains($0) })
    }

    private static func legacyWording(for kind: String) -> String? {
        kind == "UnexpectedAdminIdentity" ? adminIdentityRejected : nil
    }

    public static func isOTPRequired(_ error: Error) -> Bool { otpFailure(error) != nil }

    public static func otpFailure(_ error: Error) -> OTPFailure? {
        if let flash = error as? FlashFindError,
           case let .coreFailure(kind, _, _) = flash {
            if kind == "OTPRejected" { return .rejected }
            if kind == "NeedsOTP" { return .required }
            return nil
        }

        let text = error.localizedDescription
        let kinds = legacyKindPresent(in: text)
        if kinds.contains("OTPRejected") { return .rejected }
        if kinds.contains("NeedsOTP") { return .required }
        return nil
    }

    public static func otpPromptText(sourceName: String, failure: OTPFailure? = nil) -> String {
        switch failure {
        case .rejected:

            return "动态码输入错误，请再次输入。「\(sourceName)」没有接受刚才那 6 位数字"
                + "（验证器每 30 秒换一个新码，别用刚用过的那个，前后也别带空格）。"
        case .required, .none:
            return "「\(sourceName)」开启了登录两步验证。动态验证码是手机验证器或短信里那 6 位数字，"
                + "每次登录都不一样，本机不会保存它，所以这次需要你重新填一个。"
        }
    }

    public static func otpDialogTitle(for failure: OTPFailure?) -> String {
        failure == .rejected ? otpRejectedTitle : otpDialogTitle
    }

    public static func otpAlertIsWarning(failure: OTPFailure?) -> Bool { failure == .rejected }

    public static let otpDialogTitle = "输入两步验证动态码"

    public static let otpRejectedTitle = "动态码输入错误"

    public static func otpRetryHint(buttonTitle: String = "连接") -> String {
        "已跳过。再点一次「\(buttonTitle)」会重新弹出动态码输入框，填上手机验证器或短信中的 6 位数字即可。"
    }

    public static let authorizeDialogTitle = "在浏览器里授权这台设备"
    public static let authorizeRejectedTitle = "授权码没有被接受"

    private static func authorizationHead(sourceName: String, rejected: Bool, reopened: Bool) -> String {
        if rejected {
            return "刚才那串授权码没有被接受：「\(sourceName)」没有收下它"
                + (reopened ? "，已经重新打开了授权页面。" : "。请重新授权。")
        }
        return "「\(sourceName)」的登录要在浏览器里完成，这里没有账号密码可用。"
            + (reopened ? "授权页面已经在浏览器打开。" : "")
    }

    public static func authorizationPromptText(sourceName: String, url: URL,
                                               validFor: TimeInterval,
                                               rejected: Bool) -> String {
        let minutes = max(1, Int((validFor / 60).rounded()))
        let head = authorizationHead(sourceName: sourceName, rejected: rejected, reopened: false)
        return head
            + "授权页面已经在浏览器里打开了：登录并同意授权后，页面上会显示一串"

            + "一次性授权码。请把它粘到下面的输入框里，再点「连接」。"
            + "页面关掉了就点「重新打开授权页面」。"
            + "这串码只有 \(minutes) 分钟有效期，过期需要再来一次。\n\n\(url.absoluteString)"
    }

    public static func authorizeInlinePrompt(sourceName: String, rejected: Bool,
                                              validFor: TimeInterval) -> String {
        let minutes = max(1, Int((validFor / 60).rounded()))
        let head = authorizationHead(sourceName: sourceName, rejected: rejected, reopened: true)
        return head

            + "登录并同意授权后，把页面上那串一次性授权码粘到「授权码」框里，再点「连接」。"
            + "这串码只有 \(minutes) 分钟有效期，过期了就点一次「获取授权码」重新拿。"
    }

    public static let authorizationCancelled =
        "已取消授权。这台设备要先在浏览器里完成授权才能连接，再点一次「连接」会重新生成授权地址。"

    public static let authorizationNeededHint =
        "这台设备要在浏览器里完成授权才能连接。点「登录」会打开授权页面。"
}

public enum OTPFailure: Sendable, Equatable {

    case required

    case rejected
}

public final class ConnectionAttemptGate: Sendable {

    private let current = LockedBox(0)

    public init() {}

    @discardableResult
    public func next() -> Int {
        current.update { value in
            value += 1
            return value
        }
    }

    public func isCurrent(_ attempt: Int) -> Bool {
        attempt == current.snapshot
    }

    public func invalidate() {
        current.update { $0 += 1 }
    }
}
