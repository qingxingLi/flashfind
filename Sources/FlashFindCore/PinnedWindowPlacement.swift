import CoreGraphics
import Foundation

public enum PinnedWindowPlacement {

    public static let margin: CGFloat = 12

    public static let comfortableRows = 3

    public static var chromeHeight: CGFloat {
        SearchModuleLayout.pinnedHeaderHeight
            + SearchModuleLayout.typeBarHeight
            + SearchModuleLayout.pinnedListPadding * 2
    }

    public static func height(rows: Int, rowHeight: CGFloat) -> CGFloat {
        let visible = min(max(rows, 0), SearchModuleLayout.pinnedMaximumRows)
        return chromeHeight + CGFloat(max(visible, 1)) * rowHeight
    }

    public static func rows(inHeight height: CGFloat, rowHeight: CGFloat) -> Int {
        guard rowHeight > 0 else { return 0 }
        return Int(((height - chromeHeight) / rowHeight).rounded(.down))
    }

    public static func plan(field: CGRect,
                            intrinsicHeight: CGFloat,
                            rowHeight: CGFloat,
                            offset: CGFloat,
                            screen: CGRect,
                            gap: CGFloat = SearchModuleLayout.moduleGap) -> Plan {
        let fullRows = min(max(rows(inHeight: intrinsicHeight, rowHeight: rowHeight), 1),
                           SearchModuleLayout.pinnedMaximumRows)
        let bottom = screen.minY + margin
        let top = screen.maxY - margin
        let roomBelow = (field.minY - gap - offset) - bottom
        let roomAbove = top - (field.maxY + gap + offset)

        let fullHeight = height(rows: fullRows, rowHeight: rowHeight)

        if roomBelow >= fullHeight {
            return Plan(height: fullHeight,
                        originY: field.minY - gap - offset - fullHeight,
                        above: false,
                        visibleRows: fullRows)
        }

        let comfortable = min(comfortableRows, fullRows)
        if roomBelow >= height(rows: comfortable, rowHeight: rowHeight) {
            let fit = min(min(rows(inHeight: roomBelow, rowHeight: rowHeight), fullRows),
                          SearchModuleLayout.pinnedMaximumRows)
            let h = height(rows: fit, rowHeight: rowHeight)
            return Plan(height: h, originY: field.minY - gap - offset - h, above: false, visibleRows: fit)
        }

        if roomAbove >= fullHeight {
            return Plan(height: fullHeight,
                        originY: field.maxY + gap + offset,
                        above: true,
                        visibleRows: fullRows)
        }
        if roomAbove >= height(rows: 1, rowHeight: rowHeight) {
            let fit = min(rows(inHeight: roomAbove, rowHeight: rowHeight), fullRows)
            let h = height(rows: fit, rowHeight: rowHeight)
            return Plan(height: h, originY: field.maxY + gap + offset, above: true, visibleRows: fit)
        }

        let belowRows = min(max(rows(inHeight: roomBelow, rowHeight: rowHeight), 1), fullRows)
        let aboveRows = min(max(rows(inHeight: roomAbove, rowHeight: rowHeight), 1), fullRows)
        if aboveRows > belowRows {
            return Plan(height: height(rows: aboveRows, rowHeight: rowHeight),
                        originY: field.maxY + gap + offset,
                        above: true,
                        visibleRows: aboveRows)
        }
        return Plan(height: height(rows: belowRows, rowHeight: rowHeight),
                    originY: field.minY - gap - offset - height(rows: belowRows, rowHeight: rowHeight),
                    above: false,
                    visibleRows: belowRows)
    }

    public static func frame(field: CGRect, plan: Plan, width: CGFloat, offset: CGFloat) -> CGRect {
        CGRect(x: field.minX + offset,
               y: plan.originY,
               width: width,
               height: plan.height)
    }

    public struct Plan: Equatable, Sendable {

        public let height: CGFloat

        public let originY: CGFloat

        public let above: Bool

        public let visibleRows: Int

        public init(height: CGFloat, originY: CGFloat, above: Bool, visibleRows: Int) {
            self.height = height
            self.originY = originY
            self.above = above
            self.visibleRows = visibleRows
        }
    }
}
