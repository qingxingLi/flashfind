import Foundation

public enum OpenFailureText {
    public static func describe(_ error: Error) -> String {
        if let mount = error as? SMBMountService.MountError {
            return mount.errorDescription ?? "无法连接共享"
        }
        if let flash = error as? FlashFindError {
            switch flash {
            case let .message(text):
                return text
            case let .coreFailure(kind, reason, apiCode):
                return NASSearchFailureText.describe(kind: kind, apiCode: apiCode, reason: reason)
            case .authorizationRequired:
                return "这台设备需要先在浏览器里完成授权，请回到来源设置重新连接一次"
            }
        }
        return error.localizedDescription
    }

    public static func manualConnectURL(_ error: Error) -> String? {
        (error as? SMBMountService.MountError)?.manualConnectURL
    }

    public static func banner(_ error: Error) -> (message: String, smbURL: String?) {
        (describe(error), manualConnectURL(error))
    }
}
