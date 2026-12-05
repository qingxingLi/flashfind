import XCTest
@testable import FlashFindCore

final class FlashFindTypographyTests: XCTestCase {

    private var allStyles: [(String, FlashFindTextStyle)] {
        [
            ("searchField", FlashFindTypography.searchField),
            ("fieldHint", FlashFindTypography.fieldHint),
            ("resultName", FlashFindTypography.resultName),
            ("resultPath", FlashFindTypography.resultPath),
            ("sourceBadge", FlashFindTypography.sourceBadge),
            ("segmentLabel", FlashFindTypography.segmentLabel),
            ("segmentLabelSelected", FlashFindTypography.segmentLabelSelected),
            ("sidebarTitle", FlashFindTypography.sidebarTitle),
            ("sidebarTitleSelected", FlashFindTypography.sidebarTitleSelected),
            ("sidebarSubtitle", FlashFindTypography.sidebarSubtitle),
            ("stateTitle", FlashFindTypography.stateTitle),
            ("stateDetail", FlashFindTypography.stateDetail),
            ("statusBar", FlashFindTypography.statusBar),
            ("sectionHeader", FlashFindTypography.sectionHeader),
            ("footer", FlashFindTypography.footer),
            ("bannerTitle", FlashFindTypography.bannerTitle),
            ("pinnedTitle", FlashFindTypography.pinnedTitle),
            ("pinnedCount", FlashFindTypography.pinnedCount),
            ("pinnedEmpty", FlashFindTypography.pinnedEmpty),
            ("settingsPageTitle", FlashFindTypography.settingsPageTitle),
            ("settingsSectionHeader", FlashFindTypography.settingsSectionHeader),
            ("settingsBody", FlashFindTypography.settingsBody),
            ("settingsBodyEmphasis", FlashFindTypography.settingsBodyEmphasis),
            ("settingsBodyStrong", FlashFindTypography.settingsBodyStrong),
            ("settingsCaption", FlashFindTypography.settingsCaption),
        ]
    }

    func testSizeLadderStrictlyDecreases() {
        let ladder = FlashFindTypography.sizeLadder
        XCTAssertGreaterThanOrEqual(ladder.count, 5, "阶梯少于五档就撑不起层级")
        for (index, size) in ladder.enumerated().dropFirst() {
            XCTAssertLessThan(size, ladder[index - 1],
                              "第 \(index) 档（\(size)pt）没有比上一档（\(ladder[index - 1])pt）小")
        }
        XCTAssertEqual(Set(ladder).count, ladder.count, "阶梯里出现了重复字号")
    }

    func testWeightsStayWithinThreeLevels() {
        let allowed: Set<CGFloat> = [0, 0.4, 0.6]
        for (name, style) in allStyles {
            XCTAssertTrue(allowed.contains(style.weight),
                          "\(name) 的字重 \(style.weight) 不在三档之内")
        }
    }

    func testTrackingStaysTightButNotCrushed() {
        for (name, style) in allStyles {
            XCTAssertLessThanOrEqual(style.tracking, 0, "\(name) 的字距是正的，会把字拉开")
            XCTAssertGreaterThanOrEqual(style.tracking, -0.4, "\(name) 的字距过紧，中文会并字")
        }
    }

    func testResultNameOutweighsItsOwnPath() {
        XCTAssertGreaterThan(FlashFindTypography.resultName.weight,
                             FlashFindTypography.resultPath.weight)
        XCTAssertGreaterThanOrEqual(FlashFindTypography.resultName.weight, 0.6,
                                    "文件名必须到 semibold 才有 Spotlight 那种扎实感")
    }

    func testHeadersAreHeavierThanBody() {
        XCTAssertGreaterThan(FlashFindTypography.sectionHeader.weight,
                             FlashFindTypography.stateDetail.weight)
        XCTAssertGreaterThan(FlashFindTypography.settingsPageTitle.weight,
                             FlashFindTypography.settingsBody.weight)
        XCTAssertGreaterThan(FlashFindTypography.settingsBodyStrong.weight,
                             FlashFindTypography.settingsBody.weight)
    }

    func testSettingsStylesReuseSettingsTypographySizes() {
        XCTAssertEqual(FlashFindTypography.settingsPageTitle.size, SettingsTypography.pageTitle)
        XCTAssertEqual(FlashFindTypography.settingsSectionHeader.size, SettingsTypography.sectionHeader)
        XCTAssertEqual(FlashFindTypography.settingsBody.size, SettingsTypography.body)
        XCTAssertEqual(FlashFindTypography.settingsCaption.size, SettingsTypography.caption)
    }

    func testResultNameIsPixelAlignedOnRetina() {
        let pixels = FlashFindTypography.resultName.size * 2
        XCTAssertEqual(pixels, pixels.rounded(), accuracy: 0.0001,
                       "结果名字号在 2x 下不是整数像素")
    }
}
