import Foundation

public enum NASSourceRename {

    public static func normalized(_ raw: String) -> String {
        var out = ""
        out.reserveCapacity(raw.count)
        var lastWasSpace = false
        for ch in raw {
            if ch.isNewline || ch == "\t" {
                if !lastWasSpace { out.append(" "); lastWasSpace = true }
            } else {
                out.append(ch)
                lastWasSpace = false
            }
        }
        return out
    }

    public static func isRename(stored: String, to raw: String) -> Bool {
        normalized(raw) != stored
    }
}
