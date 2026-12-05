import Foundation

public enum SearchGlassEdge {

    public struct Stroke: Equatable, Sendable {
        public let red: Double
        public let green: Double
        public let blue: Double
        public let alpha: Double

        public init(red: Double, green: Double, blue: Double, alpha: Double) {
            self.red = red
            self.green = green
            self.blue = blue
            self.alpha = alpha
        }

        public static func black(_ alpha: Double) -> Stroke { Stroke(red: 0, green: 0, blue: 0, alpha: alpha) }
        public static func white(_ alpha: Double) -> Stroke { Stroke(red: 1, green: 1, blue: 1, alpha: alpha) }
    }

    public static let strokeWidth: CGFloat = 1

    public static let highlightWidth: CGFloat = 1

    public static func outer(dark: Bool) -> Stroke {
        dark ? .white(0.18) : .black(0.22)
    }

    public static func innerHighlight(dark: Bool) -> Stroke {
        dark ? .white(0.30) : .white(0.35)
    }

    public static let innerHighlightBottomAlpha: Double = 0

    public static func lens(dark: Bool) -> Stroke {
        dark ? .white(0.35) : .black(0.10)
    }

    public static func lensHighlight(dark: Bool) -> Stroke {
        dark ? .white(0.22) : .white(0.70)
    }

    public static let lensStrokeWidth: CGFloat = 0.8

    public static func lensRim(dark: Bool) -> Stroke {
        Stroke(red: 0.36, green: 0.88, blue: 1.00, alpha: dark ? 0.42 : 0.18)
    }

    public static func lensRimFar(dark: Bool) -> Stroke {
        Stroke(red: 0.48, green: 0.60, blue: 1.00, alpha: dark ? 0.30 : 0.12)
    }

    public static let lensRimWidth: CGFloat = 1.4

    public static func lensSpecular(dark: Bool) -> Stroke {
        dark ? .white(0.20) : .white(0.55)
    }

    public static let lensSpecularRadius: CGFloat = 46
}
