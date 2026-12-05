import Foundation

public enum SearchSelectionInk {

    public struct Blue: Equatable, Sendable {
        public let red: Double
        public let green: Double
        public let blue: Double

        public init(red: Double, green: Double, blue: Double) {
            self.red = red
            self.green = green
            self.blue = blue
        }

        static func hex(_ value: UInt32) -> Blue {
            Blue(red: Double((value >> 16) & 0xFF) / 255,
                 green: Double((value >> 8) & 0xFF) / 255,
                 blue: Double(value & 0xFF) / 255)
        }

        static let white = Blue(red: 1, green: 1, blue: 1)
        static let black = Blue(red: 0, green: 0, blue: 0)

        public func mixed(with other: Blue, _ t: Double) -> Blue {
            let k = min(max(t, 0), 1)
            return Blue(red: red + (other.red - red) * k,
                        green: green + (other.green - green) * k,
                        blue: blue + (other.blue - blue) * k)
        }
    }

    public struct Ink: Equatable, Sendable {
        public let red: Double
        public let green: Double
        public let blue: Double
        public let alpha: Double
    }

    public static func settled(dark: Bool) -> Blue {
        dark ? .hex(0x64D2FF) : .hex(0x0A84FF)
    }

    public static func moving(dark: Bool) -> Blue {
        dark ? .hex(0x0A84FF) : .hex(0x0055C8)
    }

    public static func base(dark: Bool) -> Blue {
        dark ? .white : .black
    }

    public static let baseAlpha: Double = 0.847

    public static let inkFalloff: CGFloat = 1.0

    public static let settleFalloff: CGFloat = 0.35

    public static func weight(rowDistance: CGFloat) -> Double {
        guard rowDistance.isFinite else { return 0 }
        let distance = abs(rowDistance)
        guard distance < inkFalloff else { return 0 }
        if distance <= 0.5 { return 1 }
        return Double((inkFalloff - distance) / (inkFalloff - 0.5))
    }

    public static func settleFraction(rowDistance: CGFloat) -> Double {
        guard rowDistance.isFinite else { return 0 }
        let distance = abs(rowDistance)
        guard distance < settleFalloff else { return 0 }
        return Double(1 - distance / settleFalloff)
    }

    public static func ink(rowDistance: CGFloat, presence: Double = 1, dark: Bool) -> Ink {
        let shown = min(max(presence.isFinite ? presence : 0, 0), 1)
        let amount = weight(rowDistance: rowDistance) * shown
        let base = self.base(dark: dark)
        guard amount > 0 else {
            return Ink(red: base.red, green: base.green, blue: base.blue, alpha: baseAlpha)
        }
        let target = moving(dark: dark).mixed(with: settled(dark: dark),
                                              settleFraction(rowDistance: rowDistance) * shown)
        let rgb = base.mixed(with: target, amount)

        return Ink(red: rgb.red, green: rgb.green, blue: rgb.blue,
                   alpha: baseAlpha + (1 - baseAlpha) * amount)
    }
}
