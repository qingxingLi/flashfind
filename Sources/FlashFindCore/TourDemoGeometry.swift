import CoreGraphics

public enum ResultsToolbarGeometry {
    public static let pinButtonSize: CGFloat = 28

    public static let pinTrailingInset: CGFloat = SearchModuleLayout.fieldInset - 10

    public static func pinButton(inResults results: CGRect,
                                 typeBarHeight: CGFloat = SearchModuleLayout.typeBarHeight) -> CGRect {
        CGRect(x: results.maxX - pinTrailingInset - pinButtonSize,
               y: results.maxY - typeBarHeight + (typeBarHeight - pinButtonSize) / 2,
               width: pinButtonSize,
               height: pinButtonSize)
    }
}

public enum TourDemoGeometry {

    public static func pinnedWindow(field: CGRect, size: CGSize, visible: CGRect) -> CGRect {
        let top = field.minY - SearchModuleLayout.moduleGap
        let y = max(visible.minY + PinnedWindowPlacement.margin, top - size.height)
        return CGRect(x: field.minX, y: y, width: size.width, height: size.height)
    }
}
