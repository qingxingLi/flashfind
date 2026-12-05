import XCTest
@testable import FlashFindCore

final class SearchSelectionInkTests: XCTestCase {

    func testLensCentreIsTheSettledSkyBlue() {
        let ink = SearchSelectionInk.ink(rowDistance: 0, dark: true)
        XCTAssertEqual(ink.red, 0x64 / 255 as Double, accuracy: 1e-9, "R = 0x64")
        XCTAssertEqual(ink.green, 0xD2 / 255 as Double, accuracy: 1e-9, "G = 0xD2")
        XCTAssertEqual(ink.blue, 1.0, accuracy: 1e-9, "B = 0xFF")
        XCTAssertEqual(ink.alpha, 1, accuracy: 1e-9,
                       "停稳后的蓝要实：压在玻璃上还要发灰就等于没染")
    }

    func testLightAppearanceSettlesOnTheSystemBlue() {
        let ink = SearchSelectionInk.ink(rowDistance: 0, dark: false)
        XCTAssertEqual(ink.red, 0x0A / 255 as Double, accuracy: 1e-3)
        XCTAssertEqual(ink.green, 0x84 / 255 as Double, accuracy: 1e-3)
        XCTAssertEqual(ink.blue, 1.0, accuracy: 1e-3)
    }

    func testLightInkIsReadableOnLightGlass() {
        let ink = SearchSelectionInk.ink(rowDistance: 0, dark: false)
        let contrast = (1.0 + 0.05) / (relativeLuminance(ink) + 0.05)
        XCTAssertGreaterThan(contrast, 3.0,
                             "浅色选中字的对比度只有 \(contrast):1，压在浅玻璃上会读不出来")
    }

    func testSettledBlueIsLighterThanTheMovingBlue() {
        for dark in [true, false] {
            let settled = relativeLuminance(SearchSelectionInk.ink(rowDistance: 0, dark: dark))
            let moving = relativeLuminance(SearchSelectionInk.ink(rowDistance: 0.5, dark: dark))
            XCTAssertGreaterThan(settled, moving,
                                 "\(dark ? "深色" : "浅色")：停稳那一档必须比移动中更亮")
        }
        let darkSettled = relativeLuminance(SearchSelectionInk.ink(rowDistance: 0, dark: true))
        let darkMoving = relativeLuminance(SearchSelectionInk.ink(rowDistance: 0.5, dark: true))
        XCTAssertGreaterThan(darkSettled, darkMoving + 0.15)
    }

    private func relativeLuminance(_ ink: SearchSelectionInk.Ink) -> Double {
        func linear(_ channel: Double) -> Double {
            channel <= 0.03928 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(ink.red) + 0.7152 * linear(ink.green) + 0.0722 * linear(ink.blue)
    }

    func testRowsBetweenTwoPositionsCrossFade() {
        XCTAssertEqual(SearchSelectionInk.weight(rowDistance: 0), 1, accuracy: 1e-9)
        XCTAssertEqual(SearchSelectionInk.weight(rowDistance: 0.5), 1, accuracy: 1e-9)
        XCTAssertEqual(SearchSelectionInk.weight(rowDistance: 0.75), 0.5, accuracy: 1e-9)
        XCTAssertEqual(SearchSelectionInk.weight(rowDistance: 1), 0, accuracy: 1e-9)
        XCTAssertEqual(SearchSelectionInk.weight(rowDistance: 4), 0, accuracy: 1e-9)

        let upper = SearchSelectionInk.ink(rowDistance: 0.5, dark: true)
        let lower = SearchSelectionInk.ink(rowDistance: -0.5, dark: true)
        XCTAssertEqual(upper, lower, "上下两行的曲线必须对称，否则遮罩上滑下滑观感不一样")
    }

    func testColourHasNoStepAlongTheWholeRamp() {
        var previous = SearchSelectionInk.ink(rowDistance: 1.2, dark: true)
        var largestStep = 0.0
        for step in stride(from: 1.19, through: 0.0, by: -0.01) {
            let ink = SearchSelectionInk.ink(rowDistance: CGFloat(step), dark: true)
            let delta = abs(ink.red - previous.red)
                + abs(ink.green - previous.green)
                + abs(ink.blue - previous.blue)
                + abs(ink.alpha - previous.alpha)
            largestStep = max(largestStep, delta)
            previous = ink
        }
        XCTAssertLessThan(largestStep, 0.06,
                          "0.01 行内颜色跳了 \(largestStep)：曲线上有台阶，遮罩落位时会闪")
    }

    func testRowOutsideTheLensKeepsTheSystemLabelColour() {
        let light = SearchSelectionInk.ink(rowDistance: 3, dark: false)
        XCTAssertEqual(light.red, 0, accuracy: 1e-9)
        XCTAssertEqual(light.green, 0, accuracy: 1e-9)
        XCTAssertEqual(light.blue, 0, accuracy: 1e-9)
        XCTAssertEqual(light.alpha, SearchSelectionInk.baseAlpha, accuracy: 1e-9)

        let dark = SearchSelectionInk.ink(rowDistance: 3, dark: true)
        XCTAssertEqual(dark.red, 1, accuracy: 1e-9)
        XCTAssertEqual(dark.alpha, SearchSelectionInk.baseAlpha, accuracy: 1e-9)
    }

    func testFadingLensFadesTheInk() {
        let full = SearchSelectionInk.ink(rowDistance: 0, presence: 1, dark: true)
        let half = SearchSelectionInk.ink(rowDistance: 0, presence: 0.5, dark: true)
        XCTAssertLessThan(half.alpha, full.alpha)
        XCTAssertGreaterThan(half.alpha, SearchSelectionInk.baseAlpha)
        XCTAssertGreaterThan(half.red, 0.5, "退到一半时仍偏蓝，不能先掉回白")

        let gone = SearchSelectionInk.ink(rowDistance: 0, presence: 0, dark: true)
        XCTAssertEqual(gone.alpha, SearchSelectionInk.baseAlpha, accuracy: 1e-9)
        XCTAssertEqual(gone.red, 1, accuracy: 1e-9, "遮罩不在了就是普通字色")
    }

    func testNonFiniteDistanceFallsBackToTheLabelColour() {
        let ink = SearchSelectionInk.ink(rowDistance: .nan, dark: true)
        XCTAssertEqual(ink.alpha, SearchSelectionInk.baseAlpha, accuracy: 1e-9)
        XCTAssertEqual(ink.red, 1, accuracy: 1e-9)
        XCTAssertEqual(SearchSelectionInk.weight(rowDistance: .infinity), 0)
    }
}
