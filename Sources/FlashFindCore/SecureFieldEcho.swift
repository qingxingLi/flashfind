import Foundation

public enum SecureFieldEcho {
    public static func shouldWrite(fieldValue: String, boundValue: String, isEditing: Bool) -> Bool {
        if isEditing { return false }
        return fieldValue != boundValue
    }
}
