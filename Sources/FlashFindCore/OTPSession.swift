import Foundation

public struct OTPSession: Sendable {

    public enum Outcome: Equatable, Sendable {
        case connected
        case cancelled
        case invalidated
        case failed(String)
    }

    public init() {}

    public func run(initial: OTPFailure,
                    isValid: () -> Bool,
                    willAsk: (OTPFailure) -> Void,
                    ask: (OTPFailure) async -> String?,
                    attempt: (String) async throws -> Void,
                    describeFailure: (Error) -> String) async -> Outcome {
        var failure = initial
        while isValid() {
            willAsk(failure)
            guard let code = await ask(failure) else { return .cancelled }
            guard isValid() else { return .invalidated }
            do {
                try await attempt(code)
                return .connected
            } catch {
                guard isValid() else { return .invalidated }
                guard let next = ConnectionFailureText.otpFailure(error) else {
                    return .failed(describeFailure(error))
                }
                failure = next
            }
        }
        return .invalidated
    }
}

public enum OTPEntryPlan: Equatable, Sendable {
    case prompt(OTPFailure)
    case openPasswordWizard(reason: String)
    case reconnectWithoutCode

    public static func decide(needsOTP: Bool, hasStoredPassword: Bool,
                              otpWasRejected: Bool) -> OTPEntryPlan {
        guard needsOTP else { return .reconnectWithoutCode }
        guard hasStoredPassword else {
            return .openPasswordWizard(reason: "此账号需要动态口令。请先输入密码，再填写 OTP。")
        }
        return .prompt(otpWasRejected ? .rejected : .required)
    }
}
