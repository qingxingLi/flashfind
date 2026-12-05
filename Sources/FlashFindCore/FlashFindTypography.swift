import CoreGraphics

public struct FlashFindTextStyle: Equatable, Sendable {
    public let size: CGFloat

    public let weight: CGFloat

    public let tracking: CGFloat

    public init(size: CGFloat, weight: CGFloat = 0, tracking: CGFloat = 0) {
        self.size = size
        self.weight = weight
        self.tracking = tracking
    }
}

public typealias FlashFindTypography = FlashFindTextStyle

public extension FlashFindTextStyle {

    static let searchField = FlashFindTextStyle(size: 22, weight: 0.4, tracking: -0.4)

    static let fieldHint = FlashFindTextStyle(size: 11)

    static let resultName = FlashFindTextStyle(size: 13.5, weight: 0.6, tracking: -0.1)

    static let resultPath = FlashFindTextStyle(size: 11)

    static let sourceBadge = FlashFindTextStyle(size: 11)

    static let segmentLabel = FlashFindTextStyle(size: 12)

    static let segmentLabelSelected = FlashFindTextStyle(size: 12, weight: 0.4)

    static let sidebarTitle = FlashFindTextStyle(size: 12)

    static let sidebarTitleSelected = FlashFindTextStyle(size: 12, weight: 0.4)

    static let sidebarSubtitle = FlashFindTextStyle(size: 10)

    static let stateTitle = FlashFindTextStyle(size: 14, weight: 0.4, tracking: -0.1)

    static let stateDetail = FlashFindTextStyle(size: 13)

    static let statusBar = FlashFindTextStyle(size: 11)

    static let sectionHeader = FlashFindTextStyle(size: 13, weight: 0.6, tracking: -0.1)

    static let footer = FlashFindTextStyle(size: 11)

    static let bannerTitle = FlashFindTextStyle(size: 13, weight: 0.6, tracking: -0.1)

    static let pinnedTitle = FlashFindTextStyle(size: 13, weight: 0.6, tracking: -0.1)

    static let pinnedCount = FlashFindTextStyle(size: 11)

    static let pinnedEmpty = FlashFindTextStyle(size: 12)

    static let settingsPageTitle = FlashFindTextStyle(
        size: SettingsTypography.pageTitle, weight: 0.6, tracking: -0.3
    )

    static let settingsSectionHeader = FlashFindTextStyle(
        size: SettingsTypography.sectionHeader, weight: 0.6, tracking: -0.2
    )

    static let settingsBody = FlashFindTextStyle(size: SettingsTypography.body)

    static let settingsBodyEmphasis = FlashFindTextStyle(
        size: SettingsTypography.body, weight: 0.4
    )

    static let settingsCaption = FlashFindTextStyle(size: SettingsTypography.caption)

    static let settingsBodyStrong = FlashFindTextStyle(
        size: SettingsTypography.body, weight: 0.6
    )

    static let sizeLadder: [CGFloat] = [
        searchField.size,
        stateTitle.size,
        resultName.size,
        stateDetail.size,
        segmentLabel.size,
        resultPath.size,
    ]
}
