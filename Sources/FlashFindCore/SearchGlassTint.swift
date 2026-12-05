import Foundation

public enum SearchGlassTint {

    public static let darkAlpha: Double = 0.62

    public static let lightAlpha: Double = 0.14

    public static func alpha(dark: Bool) -> Double { dark ? darkAlpha : lightAlpha }
}
