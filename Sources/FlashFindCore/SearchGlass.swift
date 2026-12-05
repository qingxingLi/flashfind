import Foundation

public enum SearchGlassStyle: Equatable, Sendable {

    case glass

    case legacy

    public static func resolve(liquidGlassAvailable: Bool, reduceTransparency: Bool) -> SearchGlassStyle {
        (liquidGlassAvailable && !reduceTransparency) ? .glass : .legacy
    }
}

public enum SearchLens {

    public static let peakScale: CGFloat = 1.055

    public static let neighborScale: CGFloat = 0.972

    public static let falloff: CGFloat = 1.8

    public static func scale(rowDistance: CGFloat) -> CGFloat {

        guard rowDistance.isFinite else { return 1 }
        let distance = abs(rowDistance)

        if distance <= 0.5 {
            return peakScale + (1 - peakScale) * (distance / 0.5)
        }
        if distance <= 1 {
            return 1 - (1 - neighborScale) * ((distance - 0.5) / 0.5)
        }
        if distance < falloff {
            return neighborScale + (1 - neighborScale) * ((distance - 1) / (falloff - 1))
        }
        return 1
    }
}
