import CoreGraphics

/// `promptForAuthorizeCode` accessory 视图的几何计算。
///
/// 容器高度由 required / optional 项数推导，说明框从容器顶边向下排，输入框固定在
/// 底边之上；不再出现说明框顶出容器或输入框落到容器底下的情况。
public enum AuthorizeAccessoryLayout {
    public struct Frames: Equatable {
        public let containerSize: CGSize
        public let note: CGRect?
        public let optionalBoxes: [CGRect]
        public let field: CGRect
        public let openButton: CGRect
    }

    public static let width: CGFloat = 440
    public static let labelFontSize: CGFloat = 11
    public static let noteBaseHeight: CGFloat = 20
    public static let noteLineHeight: CGFloat = 15
    public static let noteGap: CGFloat = 6
    public static let topPadding: CGFloat = 4
    public static let checkboxPitch: CGFloat = 22
    public static let checkboxHeight: CGFloat = 20
    public static let checkboxBottomPadding: CGFloat = 8
    public static let inputRowHeight: CGFloat = 30

    public static func frames(requiredCount: Int, optionalCount: Int) -> Frames {
        let requiredCount = max(0, requiredCount)
        let optionalCount = max(0, optionalCount)

        let noteHeight = requiredCount == 0
            ? 0
            : noteBaseHeight + CGFloat(requiredCount) * noteLineHeight
        let noteGap = requiredCount == 0 ? 0 : self.noteGap
        let checkboxBand = optionalCount == 0
            ? 0
            : CGFloat(optionalCount) * checkboxPitch + checkboxBottomPadding
        let containerHeight = topPadding + noteHeight + noteGap + checkboxBand + inputRowHeight

        let note: CGRect? = requiredCount == 0 ? nil : CGRect(
            x: 0,
            y: containerHeight - topPadding - noteHeight,
            width: width,
            height: noteHeight)

        var boxes: [CGRect] = []
        var y = containerHeight - topPadding - noteHeight - noteGap
        for _ in 0..<optionalCount {
            y -= checkboxPitch
            boxes.append(CGRect(x: 0, y: y, width: width, height: checkboxHeight))
        }

        return Frames(containerSize: CGSize(width: width, height: containerHeight),
                      note: note,
                      optionalBoxes: boxes,
                      field: CGRect(x: 0, y: 1, width: 300, height: 24),
                      openButton: CGRect(x: 308, y: 4, width: 128, height: 26))
    }
}
