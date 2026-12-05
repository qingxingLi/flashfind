import Foundation

public enum WindowDragIntent {
    public static func isUserDrag(pointerDown: Bool, autoPlaced: Bool) -> Bool {
        pointerDown && !autoPlaced
    }
}
