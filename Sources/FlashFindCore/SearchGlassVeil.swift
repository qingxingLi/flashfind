import Foundation

public enum SearchGlassVeil {

    public static func filmAlpha(dark: Bool) -> Double { dark ? 0.10 : 0.14 }

    public static func specularAlpha(dark: Bool) -> Double { dark ? 0.22 : 0.30 }

    public static let radius: CGFloat = 220

    public static let fade: Double = 0.18
}
