import Foundation

public enum NASCredentialPick {

    public static func pick(typedPassword: String,
                            storedPassword: String?,
                            otp: String?) -> (password: String, otp: String?)? {

        let code = (otp?.isEmpty == false) ? otp : nil

        if !typedPassword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return (typedPassword, code)
        }

        if let stored = storedPassword, !stored.isEmpty {

            return (stored, code)
        }
        return nil
    }

}

public enum NASCredentialSave {

    public static func pick(sessionSecret: String?, typedPassword: String) -> String? {
        if let secret = sessionSecret?.trimmingCharacters(in: .whitespacesAndNewlines),
           !secret.isEmpty { return secret }
        if !typedPassword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return typedPassword }
        return nil
    }
}
