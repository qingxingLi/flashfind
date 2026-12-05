import Foundation

public enum SearchClickOutside {

    public static func shouldDismiss(click point: CGPoint,
                                     field: CGRect,
                                     otherVisibleWindows: [CGRect],
                                     overlayBlocksDismissal: Bool = false,
                                     systemPromptBlocksDismissal: Bool = false) -> Bool {

        if overlayBlocksDismissal { return false }

        if systemPromptBlocksDismissal { return false }
        if field.contains(point) { return false }
        for frame in otherVisibleWindows where frame.contains(point) { return false }
        return true
    }

    public struct Snapshot: Sendable {
        public let click: CGPoint
        public let field: CGRect
        public let otherVisibleWindows: [CGRect]
        public let overlayBlocksDismissal: Bool

        public let systemPromptBlocksDismissal: Bool

        public init(click: CGPoint, field: CGRect,
                    otherVisibleWindows: [CGRect],
                    overlayBlocksDismissal: Bool,
                    systemPromptBlocksDismissal: Bool = false) {
            self.click = click
            self.field = field
            self.otherVisibleWindows = otherVisibleWindows
            self.overlayBlocksDismissal = overlayBlocksDismissal
            self.systemPromptBlocksDismissal = systemPromptBlocksDismissal
        }
    }

    public static func shouldDismiss(_ snapshot: Snapshot) -> Bool {
        shouldDismiss(click: snapshot.click,
                      field: snapshot.field,
                      otherVisibleWindows: snapshot.otherVisibleWindows,
                      overlayBlocksDismissal: snapshot.overlayBlocksDismissal,
                      systemPromptBlocksDismissal: snapshot.systemPromptBlocksDismissal)
    }

    public static let overlayLayerFloor = 25

    public static func blocksDismissal(windowLayer: Int,
                                       windowBounds: CGRect,
                                       screen: CGRect) -> Bool {
        guard windowLayer > overlayLayerFloor, screen.width > 0, screen.height > 0 else { return false }
        let covered = windowBounds.intersection(screen)
        guard !covered.isNull else { return false }
        return covered.width * covered.height >= screen.width * screen.height * 0.9
    }

    /// 会弹系统授权/密码框的进程 owner 名。它们是小窗，不能套 90% 面积阈值。
    public static let systemPromptOwnerNames: Set<String> = [
        "SecurityAgent", "UserNotificationCenter", "CoreServicesUIAgent",
        "LocalAuthenticationUIAgent", "AuthenticationServicesAgent", "UniversalAccessAuthWarn"
    ]

    /// 真实授权弹窗的最小尺寸：排除系统进程常驻的 1×1 隐形窗 / 菜单栏小辅助窗。
    public static let systemPromptMinimumSize = CGSize(width: 150, height: 80)

    public static func isSystemPromptWindow(ownerName: String?,
                                            windowLayer: Int,
                                            windowBounds: CGRect) -> Bool {
        guard let ownerName, windowLayer >= 0 else { return false }
        guard windowBounds.width >= systemPromptMinimumSize.width,
              windowBounds.height >= systemPromptMinimumSize.height else { return false }
        return systemPromptOwnerNames.contains(ownerName)
    }

    /// NSEvent.mouseLocation 是 AppKit（左下原点），CGWindowList 的 bounds 是 CG（左上原点）。
    public static func cgPoint(fromAppKit point: CGPoint, primaryScreenHeight: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: primaryScreenHeight - point.y)
    }

    public static func cgRect(fromAppKit rect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(x: rect.origin.x,
               y: primaryScreenHeight - rect.origin.y - rect.height,
               width: rect.width,
               height: rect.height)
    }

    /// 系统授权弹窗直接豁免；其余沿用原来的全屏遮罩面积判定。
    public static func blocksDismissal(ownerName: String?,
                                       windowLayer: Int,
                                       windowBounds: CGRect,
                                       screen: CGRect) -> Bool {
        if isSystemPromptWindow(ownerName: ownerName, windowLayer: windowLayer,
                                windowBounds: windowBounds) { return true }
        return blocksDismissal(windowLayer: windowLayer, windowBounds: windowBounds, screen: screen)
    }
}
