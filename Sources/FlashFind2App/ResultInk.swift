import SwiftUI
import FlashFindCore

extension Color {
    init(ink value: SearchSelectionInk.Ink) {
        self.init(.sRGB, red: value.red, green: value.green, blue: value.blue, opacity: value.alpha)
    }
}

struct ResultInk: ViewModifier, Animatable {
    var position: CGFloat
    var row: CGFloat
    var presence: CGFloat
    var dark: Bool

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(position, presence) }
        set {
            position = newValue.first
            presence = newValue.second
        }
    }

    func body(content: Content) -> some View {
        content.foregroundStyle(Color(ink: SearchSelectionInk.ink(rowDistance: row - position,
                                                                  presence: Double(presence),
                                                                  dark: dark)))
    }
}

extension View {
    func resultInk(position: CGFloat, row: Int, presence: Double, dark: Bool) -> some View {
        modifier(ResultInk(position: position,
                           row: CGFloat(row),
                           presence: CGFloat(presence),
                           dark: dark))
    }
}
