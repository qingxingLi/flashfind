import Foundation

public enum SettingsSurface {

    public enum Backdrop: Equatable, Sendable {

        case pureWhite

        case windowVibrancy
    }

    public enum Card: Equatable, Sendable {

        case liquidGlass

        case glassMask

        case elevatedMaterial
    }

    public struct Style: Equatable, Sendable {
        public let backdrop: Backdrop
        public let card: Card

        public let cardShadow: Bool

        public let cardStroke: Double

        public let cardRadius: CGFloat
    }

    public static let light = Style(backdrop: .pureWhite,
                                    card: .liquidGlass,
                                    cardShadow: false,
                                    cardStroke: 0.07,
                                    cardRadius: SearchModuleLayout.moduleRadius)

    public static let lightMask = Style(backdrop: .pureWhite,
                                        card: .glassMask,
                                        cardShadow: false,
                                        cardStroke: 0.07,
                                        cardRadius: SearchModuleLayout.moduleRadius)

    public static let dark = Style(backdrop: .windowVibrancy,
                                   card: .elevatedMaterial,
                                   cardShadow: true,
                                   cardStroke: 0.10,
                                   cardRadius: SearchModuleLayout.moduleRadius)

    public static func style(isDark: Bool, liquidGlassAvailable: Bool) -> Style {
        if isDark { return dark }
        return liquidGlassAvailable ? light : lightMask
    }
}
