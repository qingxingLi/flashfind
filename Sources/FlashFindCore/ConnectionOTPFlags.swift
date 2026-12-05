import Foundation

public struct ConnectionOTPFlags: Equatable, Sendable {
    public let needsOTP: Bool
    public let otpRejected: Bool

    public static func connected() -> ConnectionOTPFlags { .init(needsOTP: false, otpRejected: false) }

    public static func failed(otpFailure: OTPFailure?) -> ConnectionOTPFlags {
        .init(needsOTP: otpFailure != nil, otpRejected: otpFailure == .rejected)
    }
}
