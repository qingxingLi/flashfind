import SwiftUI
import FlashFindCore

@MainActor private var veilHoverLogged = false

struct SearchHoverVeil: ViewModifier {
    let shape: RoundedRectangle
    let isDark: Bool

    @State private var pointer: CGPoint?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isOn: Bool { pointer != nil || PreviewHover.isForced }

    func body(content: Content) -> some View {
        content
            .overlay {
                GeometryReader { geo in

                    film
                        .overlay(alignment: .topLeading) {
                            if let spot = pointer ?? forcedSpot(in: geo.size) {
                                specular
                                    .frame(width: SearchGlassVeil.radius * 2,
                                           height: SearchGlassVeil.radius * 2)

                                    .drawingGroup()
                                    .position(spot)
                            }
                        }

                        .clipShape(shape)

                        .opacity(isOn ? 1 : 0)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .onContinuousHover { phase in
                switch phase {
                case .active(let location):
                    pointer = location
                    #if DEBUG

                    if AppEnvironment.isPreview, !veilHoverLogged {
                        veilHoverLogged = true
                        NSLog("[veil] hover active at %@", NSStringFromPoint(location))
                    }
                    #endif
                case .ended: pointer = nil
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: SearchGlassVeil.fade), value: isOn)
    }

    private var film: some View {
        shape.fill(Color.white.opacity(SearchGlassVeil.filmAlpha(dark: isDark)))
    }

    private var specular: some View {
        Circle()
            .fill(
                RadialGradient(colors: [Color.white.opacity(SearchGlassVeil.specularAlpha(dark: isDark)),
                                        Color.white.opacity(0)],
                               center: .center,
                               startRadius: 0,
                               endRadius: SearchGlassVeil.radius)
            )
    }

    private func forcedSpot(in size: CGSize) -> CGPoint? {
        guard PreviewHover.isForced else { return nil }
        if let point = PreviewHover.forcedPoint { return point }
        return CGPoint(x: size.width * 0.4, y: size.height * 0.35)
    }
}

extension View {

    func searchHoverVeil(shape: RoundedRectangle, isDark: Bool) -> some View {
        modifier(SearchHoverVeil(shape: shape, isDark: isDark))
    }
}

enum PreviewHover {
    static var isForced: Bool {
        #if DEBUG
        AppEnvironment.isPreview && ProcessInfo.processInfo.environment["FF_UI_HOVER"] == "1"
        #else
        false
        #endif
    }

    static var forcedPoint: CGPoint? {
        #if DEBUG
        guard isForced,
              let raw = ProcessInfo.processInfo.environment["FF_UI_HOVER_AT"] else { return nil }
        let parts = raw.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard parts.count == 2 else { return nil }
        return CGPoint(x: parts[0], y: parts[1])
        #else
        return nil
        #endif
    }
}
