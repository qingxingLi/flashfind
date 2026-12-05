import XCTest
@testable import FlashFindCore

final class SearchGlassStyleTests: XCTestCase {

    func testGlassWhenAvailableAndTransparencyAllowed() {
        XCTAssertEqual(SearchGlassStyle.resolve(liquidGlassAvailable: true, reduceTransparency: false),
                       .glass)
    }

    func testLegacyWhenGlassUnavailable() {
        XCTAssertEqual(SearchGlassStyle.resolve(liquidGlassAvailable: false, reduceTransparency: false),
                       .legacy)
    }

    func testReduceTransparencyFallsBackToLegacy() {
        XCTAssertEqual(SearchGlassStyle.resolve(liquidGlassAvailable: true, reduceTransparency: true),
                       .legacy)
    }

    func testBothConditionsRequired() {
        XCTAssertEqual(SearchGlassStyle.resolve(liquidGlassAvailable: false, reduceTransparency: true),
                       .legacy)
    }
}

final class SearchLensTests: XCTestCase {

    func testPeakIsAtTheLensCentre() {
        XCTAssertEqual(SearchLens.scale(rowDistance: 0), SearchLens.peakScale, accuracy: 1e-9)
        XCTAssertGreaterThan(SearchLens.scale(rowDistance: 0), 1,
                             "遮罩正中的字要变大——这是用户要的效果本体")
    }

    func testNeighbourRowIsSlightlyCompressed() {
        XCTAssertEqual(SearchLens.scale(rowDistance: 1), SearchLens.neighborScale, accuracy: 1e-9)
        XCTAssertLessThan(SearchLens.scale(rowDistance: 1), 1,
                          "★ 只看放大是不够的：没有这一档的「挤小」，遮罩滑过时看不到一涨一落")
    }

    func testFarRowsAreUntouched() {
        XCTAssertEqual(SearchLens.scale(rowDistance: SearchLens.falloff), 1, accuracy: 1e-9)
        XCTAssertEqual(SearchLens.scale(rowDistance: 4), 1, accuracy: 1e-9)
        XCTAssertEqual(SearchLens.scale(rowDistance: 99), 1, accuracy: 1e-9)
    }

    func testCurveIsSymmetric() {
        for distance in stride(from: CGFloat(0), through: 3, by: 0.1) {
            XCTAssertEqual(SearchLens.scale(rowDistance: distance),
                           SearchLens.scale(rowDistance: -distance),
                           accuracy: 1e-9, "距离 \(distance) 两侧不对称")
        }
    }

    func testCurveIsContinuousAtSegmentJoints() {
        let joints: [CGFloat] = [0.5, 1, SearchLens.falloff]
        for joint in joints {
            let before = SearchLens.scale(rowDistance: joint - 1e-4)
            let after = SearchLens.scale(rowDistance: joint + 1e-4)
            XCTAssertEqual(before, after, accuracy: 1e-3, "距离 \(joint) 处有跳变")
        }
    }

    func testCurveDecreasesThenReturnsToIdentity() {
        var previous = SearchLens.scale(rowDistance: 0)
        for distance in stride(from: CGFloat(0.05), through: 1, by: 0.05) {
            let current = SearchLens.scale(rowDistance: distance)
            XCTAssertLessThanOrEqual(current, previous + 1e-9, "距离 \(distance) 处不该回升")
            previous = current
        }
        previous = SearchLens.scale(rowDistance: 1)
        for distance in stride(from: CGFloat(1.05), to: SearchLens.falloff, by: 0.05) {
            let current = SearchLens.scale(rowDistance: distance)
            XCTAssertGreaterThanOrEqual(current, previous - 1e-9, "距离 \(distance) 处该往 1 收")
            previous = current
        }
    }

    func testScaleStaysWithinReadableRange() {
        for distance in stride(from: CGFloat(0), through: 3, by: 0.02) {
            let scale = SearchLens.scale(rowDistance: distance)
            XCTAssertLessThanOrEqual(scale, 1.08)
            XCTAssertGreaterThanOrEqual(scale, 0.95)
        }
    }

    func testNonFiniteDistanceIsIdentity() {
        XCTAssertEqual(SearchLens.scale(rowDistance: .nan), 1)
        XCTAssertEqual(SearchLens.scale(rowDistance: .infinity), 1)
    }
}
