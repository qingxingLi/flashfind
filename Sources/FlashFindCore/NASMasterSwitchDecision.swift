import Foundation

public enum NASMasterSwitchDecision {
    public static func shouldAutoEnable(enabled: Bool, explicit: Bool,
                                        allowsAutomaticChange: Bool = true) -> Bool {
        !enabled && !explicit && allowsAutomaticChange
    }
}
