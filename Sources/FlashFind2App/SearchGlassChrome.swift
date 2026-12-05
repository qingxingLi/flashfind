import SwiftUI
import FlashFindCore

enum SearchGlass {

    static var isAvailable: Bool {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) { return true }
        #endif
        return false
    }

    static func style(reduceTransparency: Bool) -> SearchGlassStyle {
        SearchGlassStyle.resolve(liquidGlassAvailable: isAvailable,
                                 reduceTransparency: reduceTransparency)
    }
}

extension Color {

    init(glassStroke stroke: SearchGlassEdge.Stroke) {
        self.init(.sRGB, red: stroke.red, green: stroke.green, blue: stroke.blue, opacity: stroke.alpha)
    }
}

struct SearchGlassLens: View {
    var cornerRadius: CGFloat = SearchModuleLayout.rowLensRadius
    @Environment(\.colorScheme) private var colorScheme
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: cornerRadius, style: .continuous) }
    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            shape
                .fill(Color.white.opacity(0.001))
                .glassEffect(.clear.interactive(), in: shape)

                .overlay { rim }
                .overlay { specular }
                .overlay { edge }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        } else {
            fallback
        }
        #else
        fallback
        #endif
    }

    private var edge: some View {

        shape.strokeBorder(Color(glassStroke: SearchGlassEdge.lens(dark: isDark)),
                           lineWidth: SearchGlassEdge.lensStrokeWidth)
            .overlay {
                shape.strokeBorder(
                    LinearGradient(colors: [Color(glassStroke: SearchGlassEdge.lensHighlight(dark: isDark)),
                                            .clear],
                                   startPoint: .top, endPoint: .bottom),
                    lineWidth: SearchGlassEdge.lensStrokeWidth)
            }
    }

    private var rim: some View {
        shape.strokeBorder(
            LinearGradient(colors: [Color(glassStroke: SearchGlassEdge.lensRim(dark: isDark)),
                                    Color(glassStroke: SearchGlassEdge.lensRimFar(dark: isDark))],
                           startPoint: .topLeading, endPoint: .bottomTrailing),
            lineWidth: SearchGlassEdge.lensRimWidth)
            .blur(radius: 0.5)
    }

    private var specular: some View {
        GeometryReader { geo in
            let radius = SearchGlassEdge.lensSpecularRadius
            RadialGradient(colors: [Color(glassStroke: SearchGlassEdge.lensSpecular(dark: isDark)),
                                    .clear],
                           center: .center, startRadius: 0, endRadius: radius)
                .frame(width: radius * 2, height: radius * 2)
                .position(x: geo.size.width * 0.16, y: geo.size.height * 0.82)
        }
    }

    private var fallback: some View {
        shape
            .fill(.ultraThinMaterial)
            .overlay { shape.strokeBorder(.white.opacity(0.25), lineWidth: 0.8) }
    }
}

struct SearchSegmentLens: View {
    let style: SearchGlassStyle
    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: SearchModuleLayout.segmentRadius, style: .continuous)
    }

    var body: some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *), style == .glass {
            shape.fill(Color.white.opacity(0.001))
                .glassEffect(.regular, in: shape)
                .overlay { shape.strokeBorder(.white.opacity(0.35), lineWidth: 0.6) }
        } else {
            fallback
        }
        #else
        fallback
        #endif
    }

    private var fallback: some View {
        shape.fill(.regularMaterial)
            .overlay { shape.strokeBorder(.white.opacity(0.30), lineWidth: 0.6) }
    }
}

struct SearchGlassLensScrollFallback: View {
    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: SearchModuleLayout.rowLensRadius, style: .continuous)
    }

    var body: some View {
        shape
            .fill(.primary.opacity(0.07))
            .overlay { shape.strokeBorder(.primary.opacity(0.10), lineWidth: 0.5) }
    }
}

struct SearchLensMagnification: ViewModifier, Animatable {

    var position: CGFloat

    var row: CGFloat

    var isActive: Bool

    var animatableData: CGFloat {
        get { position }
        set { position = newValue }
    }

    func body(content: Content) -> some View {
        content
            .scaleEffect(isActive ? SearchLens.scale(rowDistance: row - position) : 1,
                         anchor: .leading)
    }
}

extension View {

    func searchLensMagnification(position: CGFloat, row: Int, active: Bool) -> some View {
        modifier(SearchLensMagnification(position: position, row: CGFloat(row), isActive: active))
    }
}

enum SearchLegacyHighlight {
    static var hover: Color { Color(nsColor: .quaternaryLabelColor) }
    static var selection: Color { Color(nsColor: .selectedContentBackgroundColor) }
}

struct SearchModuleSurface: ViewModifier {
    let style: SearchGlassStyle
    var radius: CGFloat = SearchModuleLayout.moduleRadius

    @Environment(\.colorScheme) private var colorScheme

    private var isDark: Bool { colorScheme == .dark }

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background {
                Group {
                    if style == .glass {
                        glassShape(shape)
                    } else {
                        shape.fill(.regularMaterial)

                            .shadow(color: .black.opacity(0.16), radius: 14, y: 5)
                    }
                }

                .allowsHitTesting(false)
            }

            .clipShape(shape)

            .overlay { edge(shape) }

            .searchHoverVeil(shape: shape, isDark: isDark)
    }

    private func edge(_ shape: RoundedRectangle) -> some View {
        shape
            .strokeBorder(Color(glassStroke: SearchGlassEdge.outer(dark: isDark)),
                          lineWidth: SearchGlassEdge.strokeWidth)
            .overlay {
                shape.strokeBorder(
                    LinearGradient(colors: [Color(glassStroke: SearchGlassEdge.innerHighlight(dark: isDark)),
                                            Color(glassStroke: SearchGlassEdge.innerHighlight(dark: isDark))
                                                .opacity(SearchGlassEdge.innerHighlightBottomAlpha)],
                                   startPoint: .top, endPoint: .bottom),
                    lineWidth: SearchGlassEdge.highlightWidth)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    @ViewBuilder private func glassShape(_ shape: RoundedRectangle) -> some View {
        if isDark {
            #if compiler(>=6.2)
            if #available(macOS 26.0, *) {
                shape.fill(Color.white.opacity(0.001))
                    .glassEffect(.regular, in: shape)
                    .overlay { tint(shape) }
            } else {
                shape.fill(.regularMaterial)
            }
            #else
            shape.fill(.regularMaterial)
            #endif
        } else {

            ZStack {

                SearchBackdropBlur(cornerRadius: radius)
                tint(shape)
            }
        }
    }

    @ViewBuilder private func tint(_ shape: RoundedRectangle) -> some View {
        let alpha = SearchGlassTint.alpha(dark: isDark)
        if alpha > 0 {
            shape.fill(Color(isDark ? .black : .white).opacity(alpha)).allowsHitTesting(false)
        }
    }
}

extension View {

    func searchModuleSurface(_ style: SearchGlassStyle) -> some View {
        modifier(SearchModuleSurface(style: style))
    }
}
