import XCTest
@testable import FlashFindCore

final class SettingsTypographyTests: XCTestCase {

    func testLevelsStepDownByAPerceptibleAmount() {
        let levels = [SettingsTypography.pageTitle, SettingsTypography.sectionHeader,
                      SettingsTypography.body, SettingsTypography.caption]
        for (upper, lower) in zip(levels, levels.dropFirst()) {
            XCTAssertGreaterThanOrEqual(upper - lower, 1,
                                        "相邻层级至少差 1pt，实际差 \(upper - lower)")
        }
        XCTAssertEqual(Set(levels).count, levels.count, "四个层级必须是四个不同的字号")
    }

    func testPageTitleMatchesSystemSettingsScale() {
        XCTAssertEqual(SettingsTypography.pageTitle, 17,
                       "页面标题应贴近 macOS 系统设置标题（实测约 15.7pt，取 17）")
    }

    func testSectionHeaderStandsOutFromBody() {
        XCTAssertGreaterThanOrEqual(SettingsTypography.sectionHeader, SettingsTypography.body + 3,
                                    "分段标题必须比正文大 3pt 以上，否则用户分不清层级")
    }

    func testCaptionIsSmallerThanBody() {
        XCTAssertLessThan(SettingsTypography.caption, SettingsTypography.body)
        XCTAssertLessThanOrEqual(SettingsTypography.caption, 12)
    }

    func testAllSizesAreSane() {
        for (name, size) in [("pageTitle", SettingsTypography.pageTitle),
                             ("sectionHeader", SettingsTypography.sectionHeader),
                             ("body", SettingsTypography.body),
                             ("caption", SettingsTypography.caption)] {
            XCTAssertGreaterThan(size, 0, "\(name) 必须是正数")
            XCTAssertLessThan(size, 40, "\(name) 不该超过 40pt")
        }
    }
}
