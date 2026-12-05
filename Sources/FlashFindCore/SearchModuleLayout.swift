import Foundation

public enum SearchModuleLayout {

    public static let moduleRadius: CGFloat = 20

    public static let moduleGap: CGFloat = 10

    public static let rowLensRadius: CGFloat = 14

    public static let rowLensInset: CGFloat = 8

    public static let typeBarHeight: CGFloat = 34

    public static let fieldInset: CGFloat = 22

    public static let segmentRadius: CGFloat = 11

    public static let sidebarWidth: CGFloat = 132

    public static let sidebarRowHeight: CGFloat = 32

    public static let sidebarDividerWidth: CGFloat = 0.5

    public static let resultsVisibleRows = 7

    public static let resultsStatusBarHeight: CGFloat = 32

    public static let resultsListPadding: CGFloat = 12

    public static func resultsListHeight(rowHeight: CGFloat) -> CGFloat {
        CGFloat(resultsVisibleRows) * rowHeight + resultsListPadding + resultsStatusBarHeight
    }

    public static func resultsModuleHeight(rowHeight: CGFloat) -> CGFloat {
        typeBarHeight + resultsListHeight(rowHeight: rowHeight)
    }

    public static func showsContentModule(hasQuery: Bool, hasOpenFailure: Bool) -> Bool {
        hasQuery || hasOpenFailure
    }

    public static let pinnedWidth: CGFloat = 680

    public static let pinnedHeaderHeight: CGFloat = 38

    public static let pinnedMaximumRows = 9

    public static let pinnedListPadding: CGFloat = 6
}
