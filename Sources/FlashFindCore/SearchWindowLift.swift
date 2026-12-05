import Foundation

public enum SearchWindowLift {

    public static let margin: CGFloat = 12

    public static func plan(field: CGRect,
                            resultsHeight: CGFloat,
                            gap: CGFloat,
                            screen: CGRect) -> Plan {
        let top = screen.maxY - margin
        let bottom = screen.minY + margin
        let wanted = field.minY - gap - resultsHeight

        if wanted >= bottom {
            return Plan(fieldY: field.minY, resultsY: wanted, lifted: 0)
        }

        let blockHeight = field.height + gap + resultsHeight
        let available = top - bottom
        if blockHeight <= available {
            let centered = screen.midY - blockHeight / 2 + screen.height * 0.06
            let blockBottom = min(max(centered, bottom), top - blockHeight)
            return Plan(fieldY: blockBottom + resultsHeight + gap,
                        resultsY: blockBottom,
                        lifted: max(0, blockBottom + resultsHeight + gap - field.minY))
        }

        let capacity = max(0, top - field.maxY)
        let lift = min(bottom - wanted, capacity)
        let fieldY = field.minY + lift
        return Plan(fieldY: fieldY,
                    resultsY: max(fieldY - gap - resultsHeight, bottom),
                    lifted: lift)
    }

    public struct Plan: Equatable, Sendable {
        public let fieldY: CGFloat
        public let resultsY: CGFloat
        public let lifted: CGFloat

        public init(fieldY: CGFloat, resultsY: CGFloat, lifted: CGFloat) {
            self.fieldY = fieldY
            self.resultsY = resultsY
            self.lifted = lifted
        }
    }
}
