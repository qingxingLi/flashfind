import AppKit
import FlashFindCore

@MainActor enum ScreenOverlayProbe {

    /// CG 坐标系原点所在屏（origin == .zero）的高度，才是 AppKit→CG 换算基准。
    /// NSScreen.main 是当前焦点屏，多屏下会给出错误的高度。
    private static var primaryScreenHeight: CGFloat {
        NSScreen.screens.first(where: { $0.frame.origin == .zero })?.frame.height
            ?? NSScreen.screens.first?.frame.height ?? 0
    }

    private static var onScreenWindows: [[String: Any]] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        return (CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]]) ?? []
    }

    static func blocksDismissal(at point: CGPoint) -> Bool {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? NSScreen.main
        else { return false }
        let cgPoint = SearchClickOutside.cgPoint(fromAppKit: point,
                                                 primaryScreenHeight: primaryScreenHeight)
        let cgScreen = SearchClickOutside.cgRect(fromAppKit: screen.frame,
                                                 primaryScreenHeight: primaryScreenHeight)
        let ownPID = ProcessInfo.processInfo.processIdentifier
        for window in onScreenWindows {
            if (window[kCGWindowOwnerPID as String] as? pid_t) == ownPID { continue }
            if ((window[kCGWindowAlpha as String] as? Double) ?? 1) <= 0 { continue }
            guard let layer = window[kCGWindowLayer as String] as? Int,
                  let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  rect.contains(cgPoint) else { continue }
            let owner = window[kCGWindowOwnerName as String] as? String
            return SearchClickOutside.blocksDismissal(ownerName: owner,
                                                      windowLayer: layer,
                                                      windowBounds: rect,
                                                      screen: cgScreen)
        }
        return false
    }

    /// 屏幕上当前是否有任意系统授权弹窗（钥匙串密码 / 本地网络发现等）。
    static func hasVisibleSystemPrompt() -> Bool {
        for window in onScreenWindows {
            if ((window[kCGWindowAlpha as String] as? Double) ?? 1) <= 0 { continue }
            guard let layer = window[kCGWindowLayer as String] as? Int,
                  let owner = window[kCGWindowOwnerName as String] as? String,
                  let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  SearchClickOutside.isSystemPromptWindow(ownerName: owner,
                                                          windowLayer: layer,
                                                          windowBounds: rect) else { continue }
            return true
        }
        return false
    }
}
