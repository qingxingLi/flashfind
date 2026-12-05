import SwiftUI
import FlashFindCore

extension FlashFindTextStyle {
    var swiftUIWeight: Font.Weight {
        switch weight {
        case ..<0.2: return .regular
        case ..<0.5: return .medium
        default: return .semibold
        }
    }

    var font: Font { .system(size: size, weight: swiftUIWeight) }
}

extension View {
    func ffFont(_ style: FlashFindTextStyle) -> some View {
        font(style.font).tracking(style.tracking)
    }
}
