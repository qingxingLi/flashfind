import Foundation

public enum AuthorizeCodeField {

    public static func isInline(for vendor: NASSourceConfig.Vendor) -> Bool {
        vendor.loginMethod == .browserAuthorization
    }

    public static func normalize(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func optional(_ raw: String) -> String? {
        let code = normalize(raw)
        return code.isEmpty ? nil : code
    }
}
