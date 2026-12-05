import CoreGraphics
import Foundation

public enum BrandGlyphMetrics {
    public static let menuBarHeight: CGFloat = 18
    public static let searchFieldHeight: CGFloat = 22

    public static func fittedSize(naturalWidth: CGFloat, naturalHeight: CGFloat,
                                  height: CGFloat) -> CGSize {
        guard height > 0, height.isFinite else { return .zero }
        guard naturalWidth > 0, naturalHeight > 0,
              naturalWidth.isFinite, naturalHeight.isFinite else {
            return CGSize(width: height, height: height)
        }
        return CGSize(width: height * (naturalWidth / naturalHeight), height: height)
    }
}
