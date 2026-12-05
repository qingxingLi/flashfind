import Foundation

public enum DeviceTimestamp {

    private static let withFraction = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

    private static let withoutFraction = Date.ISO8601FormatStyle(includingFractionalSeconds: false)

    public static func parse(_ raw: String) -> Date? {
        if let date = try? withFraction.parse(raw) { return date }
        return try? withoutFraction.parse(raw)
    }
}
