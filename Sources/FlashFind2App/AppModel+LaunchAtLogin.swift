import AppKit
import SwiftUI
import Combine
import FlashFindCore

extension AppModel {

    func setLaunchAtLogin(_ value: Bool) {
        guard !AppEnvironment.isPreview || fixtureMode else { status = "UI 预览不修改真实设置"; return }
        if let failure = LaunchAtLogin.set(value) {
            launchAtLoginMessage = "没能\(value ? "开启" : "关闭")「登录时启动」：\(failure)"
        } else {
            launchAtLoginMessage = nil
        }
        launchAtLogin = LaunchAtLogin.isEnabled
    }

    func refreshLaunchAtLogin() {
        launchAtLogin = LaunchAtLogin.isEnabled
    }
}
