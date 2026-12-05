import Foundation

public enum OfflineLocationDecision {

    public static func isSourceReady(sourceID: String,
                                     configs: [(id: String, sourceID: String)],
                                     readyByConfigID: [String: Bool]) -> Bool {
        guard let config = configs.first(where: { $0.sourceID == sourceID }) else { return false }
        return readyByConfigID[config.id] == true
    }

    public static func shouldConnectNow(targetSourceID: String?,
                                        configs: [(id: String, sourceID: String)],
                                        readyByConfigID: [String: Bool]) -> Bool {
        guard let targetSourceID else { return false }
        return !isSourceReady(sourceID: targetSourceID, configs: configs, readyByConfigID: readyByConfigID)
    }

    public static func readyForCommandSource(configID: String,
                                             readyByConfigID: [String: Bool],
                                             demoSourcesActive: Bool) -> Bool {
        demoSourcesActive || readyByConfigID[configID] == true
    }

    public static func shouldPromptOTPInteractively(isUserInitiated: Bool) -> Bool {
        isUserInitiated
    }

    public static func connectionWarning(connectStarted: Bool, displayName: String) -> String {
        connectStarted ? "正在连接 \(displayName)…" : "\(displayName) 未连接，请先在设置里登录"
    }
}
