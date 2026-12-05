import XCTest
import CoreGraphics
@testable import FlashFindCore

final class BrandGlyphMetricsTests: XCTestCase {

    func testFittedSizePreservesAspectRatio() {
        let square = BrandGlyphMetrics.fittedSize(naturalWidth: 36, naturalHeight: 36, height: 22)
        XCTAssertEqual(square.height, 22, accuracy: 0.001, "目标高度必须原样落到结果上")
        XCTAssertEqual(square.width, 22, accuracy: 0.001, "方形素材缩放后仍是方形")

        let wide = BrandGlyphMetrics.fittedSize(naturalWidth: 36, naturalHeight: 24, height: 18)
        XCTAssertEqual(wide.height, 18, accuracy: 0.001)
        XCTAssertEqual(wide.width, 27, accuracy: 0.001,
                       "36:24 的素材压到 18pt 高，宽必须是 27，不能是 18")

        let tall = BrandGlyphMetrics.fittedSize(naturalWidth: 24, naturalHeight: 36, height: 18)
        XCTAssertEqual(tall.height, 18, accuracy: 0.001)
        XCTAssertEqual(tall.width, 12, accuracy: 0.001,
                       "24:36 的素材压到 18pt 高，宽必须是 12，不能是 18")
    }

    func testFittedSizeReturnsZeroForNonPositiveHeight() {
        XCTAssertEqual(BrandGlyphMetrics.fittedSize(naturalWidth: 36, naturalHeight: 36, height: 0), .zero)
        XCTAssertEqual(BrandGlyphMetrics.fittedSize(naturalWidth: 36, naturalHeight: 36, height: -4), .zero)
    }

    func testFittedSizeReturnsZeroForNonFiniteHeight() {
        XCTAssertEqual(BrandGlyphMetrics.fittedSize(naturalWidth: 36, naturalHeight: 36,
                                                    height: .infinity), .zero)
        XCTAssertEqual(BrandGlyphMetrics.fittedSize(naturalWidth: 36, naturalHeight: 36,
                                                    height: .nan), .zero)
    }

    func testFittedSizeFallsBackToSquareWhenArtworkSizeIsUnknown() {
        for (w, h) in [(CGFloat(0), CGFloat(36)), (CGFloat(36), CGFloat(0)),
                       (CGFloat(-1), CGFloat(36)), (CGFloat(36), CGFloat(-1))] {
            let size = BrandGlyphMetrics.fittedSize(naturalWidth: w, naturalHeight: h, height: 22)
            XCTAssertEqual(size.width, 22, accuracy: 0.001, "素材尺寸非法时应按正方形兜底")
            XCTAssertEqual(size.height, 22, accuracy: 0.001)
            XCTAssertTrue(size.width.isFinite && size.height.isFinite, "兜底也不能吐出非有限值")
        }
    }

    func testDocumentedHeights() {
        XCTAssertEqual(BrandGlyphMetrics.menuBarHeight, 18, "状态栏图标高 18pt（macOS 惯例）")
        XCTAssertEqual(BrandGlyphMetrics.searchFieldHeight, 22,
                       "搜索框前导图标高 22pt：与输入文字同高")
    }
}
