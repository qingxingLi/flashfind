import AppKit

enum PointerButton {
    static var isDown: Bool { NSEvent.pressedMouseButtons & 1 != 0 }
}
