import Foundation

public enum QuitHoldPolicy {
    public static let quitKeyCode: UInt16 = 12
    public static let holdDuration: TimeInterval = 1.2
    public static let tickInterval: TimeInterval = 1.0 / 60

    public static func isQuitKeyDown(keyCode: UInt16, hasCommand: Bool,
                                     hasOtherModifiers: Bool, isRepeat: Bool) -> Bool {
        keyCode == quitKeyCode && hasCommand && !hasOtherModifiers && !isRepeat
    }

    public static func progress(elapsed: TimeInterval,
                                duration: TimeInterval = holdDuration) -> Double {
        guard duration > 0 else { return 1 }
        return min(1, max(0, elapsed / duration))
    }

    public static func shouldTerminate(progress: Double) -> Bool { progress >= 1 }
}
