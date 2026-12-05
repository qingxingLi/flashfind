import XCTest
@testable import FlashFindCore

final class SettingsSurfaceTests: XCTestCase {

    func testLightBackdropIsPureWhite() {
        let style = SettingsSurface.style(isDark: false, liquidGlassAvailable: true)
        XCTAssertEqual(style.backdrop, .pureWhite,
                       "浅色整窗要纯白：半透明桌面材质正是那片灰白的来源")
    }

    func testLightCardUsesTheSameLiquidGlassAsTheSearchModules() {
        let style = SettingsSurface.style(isDark: false, liquidGlassAvailable: true)
        XCTAssertEqual(style.card, .liquidGlass, "浅色卡片要用与搜索模块同一套 Liquid Glass")
        XCTAssertFalse(style.cardShadow, "★ 浅色卡片不许有投影：用户要的就是去掉那片灰白阴影")
        XCTAssertGreaterThan(style.cardStroke, 0,
                             "没有投影之后，卡片只能靠一道描边从白底上分出来")
        XCTAssertEqual(style.cardRadius, SearchModuleLayout.moduleRadius,
                       "卡片圆角要跟搜索模块同值（「跟着搜索这一块走」）")
    }

    func testLightFallsBackToGlassMaskWithTheSameGeometry() {
        let style = SettingsSurface.style(isDark: false, liquidGlassAvailable: false)
        XCTAssertEqual(style.card, .glassMask, "没有玻璃能力时退回玻璃遮罩")
        XCTAssertFalse(style.cardShadow, "替身同样不许有投影")
        XCTAssertEqual(style.cardRadius,
                       SettingsSurface.style(isDark: false, liquidGlassAvailable: true).cardRadius,
                       "有没有玻璃能力，形状必须是同一个")
    }

    func testDarkKeepsTodayAppearance() {
        let style = SettingsSurface.style(isDark: true, liquidGlassAvailable: true)
        XCTAssertEqual(style.backdrop, .windowVibrancy,
                       "深色维持现状：系统窗口毛玻璃")
        XCTAssertEqual(style.card, .elevatedMaterial,
                       "深色维持现状：带层次的材质卡，不是玻璃卡")
        XCTAssertTrue(style.cardShadow, "深色的投影要留着，这次只改浅色")
    }

    func testDarkDoesNotDependOnGlassAvailability() {
        XCTAssertEqual(SettingsSurface.style(isDark: true, liquidGlassAvailable: true),
                       SettingsSurface.style(isDark: true, liquidGlassAvailable: false))
    }

    func testCardRadiusIsTheSameInBothAppearances() {
        XCTAssertEqual(SettingsSurface.style(isDark: false, liquidGlassAvailable: true).cardRadius,
                       SettingsSurface.style(isDark: true, liquidGlassAvailable: true).cardRadius,
                       "深浅色不许各用一套圆角")
    }

    func testStyleIsDecidedInOnePlace() {
        XCTAssertNotEqual(SettingsSurface.style(isDark: false, liquidGlassAvailable: true),
                          SettingsSurface.style(isDark: true, liquidGlassAvailable: true),
                          "浅色与深色必须是两套不同的表面，否则用户看不到这次改动")
        XCTAssertEqual(SettingsSurface.style(isDark: false, liquidGlassAvailable: true),
                       SettingsSurface.light)
        XCTAssertEqual(SettingsSurface.style(isDark: false, liquidGlassAvailable: false),
                       SettingsSurface.lightMask)
        XCTAssertEqual(SettingsSurface.style(isDark: true, liquidGlassAvailable: true),
                       SettingsSurface.dark)
    }
}
