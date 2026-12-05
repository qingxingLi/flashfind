import Foundation

public enum ResultAgeText {

    public static func relative(modified: Date?, now: Date) -> String? {
        guard let modified else { return nil }
        let seconds = now.timeIntervalSince(modified)
        if seconds < 60 { return "刚刚" }
        if seconds < 3_600 { return "\(Int(seconds / 60)) 分钟前" }
        if seconds < 86_400 { return "\(Int(seconds / 3_600)) 小时前" }
        if seconds < 7 * 86_400 { return "\(Int(seconds / 86_400)) 天前" }
        return dateFormatter.string(from: modified)
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
}
