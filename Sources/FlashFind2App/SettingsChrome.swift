import AppKit
import SwiftUI
import FlashFindCore

enum SettingsGlass {
    static func isAvailable(reduceTransparency: Bool) -> Bool {
        SearchGlass.isAvailable && !reduceTransparency
    }

    static func style(isDark: Bool, reduceTransparency: Bool) -> SettingsSurface.Style {
        SettingsSurface.style(isDark: isDark,
                              liquidGlassAvailable: isAvailable(reduceTransparency: reduceTransparency))
    }
}

struct SettingsBackdrop: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let style = SettingsGlass.style(isDark: scheme == .dark, reduceTransparency: reduceTransparency)
        ZStack {
            switch style.backdrop {
            case .pureWhite: Color.white
            case .windowVibrancy: WindowBackdrop()
            }

            SettingsWindowTint()
        }
    }
}

private struct SettingsWindowTint: NSViewRepresentable {
    @Environment(\.colorScheme) private var scheme

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        let dark = scheme == .dark
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            if dark {

                window.backgroundColor = .windowBackgroundColor
                window.titlebarAppearsTransparent = false
            } else {
                window.backgroundColor = .white

                window.titlebarAppearsTransparent = true
            }
        }
    }
}

struct SettingsCard<Content: View>: View {

    private let title: String?
    private let footer: String?
    private let content: Content

    init(_ title: String? = nil, footer: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.footer = footer
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let title {
                Text(title)
                    .ffFont(.settingsSectionHeader)
                    .padding(.leading, 2)
            }

            VStack(spacing: 0) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background { SettingsCardSurface() }

            if let footer {
                Text(footer)
                    .ffFont(.settingsCaption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 2)
            }
        }
    }
}

struct SettingsCardSurface: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let style = SettingsGlass.style(isDark: scheme == .dark, reduceTransparency: reduceTransparency)
        surface(style)
    }

    @ViewBuilder private func surface(_ style: SettingsSurface.Style) -> some View {
        let shape = RoundedRectangle(cornerRadius: style.cardRadius, style: .continuous)
        switch style.card {
        case .liquidGlass:
            liquidGlass(shape, style)

        case .glassMask:
            glassMask(shape, style)

        case .elevatedMaterial:

            shape
                .fill(Color.white.opacity(0.06))
                .overlay { shape.strokeBorder(Color.white.opacity(style.cardStroke), lineWidth: 0.5) }
                .compositingGroup()
                .shadow(color: .black.opacity(style.cardShadow ? 0.28 : 0), radius: 7, y: 2)
        }
    }

    @ViewBuilder private func liquidGlass(_ shape: RoundedRectangle,
                                         _ style: SettingsSurface.Style) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            shape
                .fill(Color.white.opacity(0.001))
                .glassEffect(.regular, in: shape)
                .overlay { shape.strokeBorder(Color.black.opacity(style.cardStroke), lineWidth: 0.5) }
                .clipShape(shape)
        } else {
            glassMask(shape, style)
        }
        #else
        glassMask(shape, style)
        #endif
    }

    private func glassMask(_ shape: RoundedRectangle, _ style: SettingsSurface.Style) -> some View {
        shape
            .fill(.ultraThinMaterial)
            .overlay { shape.fill(Color.black.opacity(0.02)) }
            .overlay {

                shape.fill(
                    LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0.0)],
                                   startPoint: .top, endPoint: .bottom)
                )
            }
            .overlay { shape.strokeBorder(Color.black.opacity(style.cardStroke), lineWidth: 0.5) }
    }
}

extension View {
    func settingsRow(inset: CGFloat = 14) -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, inset)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
    }
}

struct SettingsSwitchRow: View {
    private let label: String
    @Binding private var isOn: Bool

    init(_ label: String, isOn: Binding<Bool>) {
        self.label = label
        _isOn = isOn
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(label).ffFont(.settingsBody)
            Spacer(minLength: 12)
            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .accessibilityLabel(label)
        }
    }
}

struct SettingsRowDivider: View {
    var inset: CGFloat = 14

    var body: some View {
        Divider()
            .padding(.leading, inset)
            .opacity(0.55)
    }
}

struct SettingsLabeledRow<Content: View>: View {
    private let label: String
    private let content: Content

    init(_ label: String, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(label).ffFont(.settingsBody)
            Spacer(minLength: 12)
            content
        }
    }
}

struct SettingsPanePicker: View {
    @Binding var selection: SettingsPane
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var scheme
    @Namespace private var indicator

    var body: some View {
        HStack(spacing: 3) {
            ForEach(SettingsPane.allCases) { item in
                segment(item)
            }
        }
        .padding(5)
        .background { track }
        .overlay {

            Capsule(style: .continuous)
                .strokeBorder(borderColor, lineWidth: 0.5)
        }

        .accessibilityElement(children: .contain)
        .accessibilityLabel("设置页面")
        .accessibilityIdentifier("settings-pane-picker")

        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.80),
                   value: selection)
        .task { await switchPaneInPreviewIfRequested() }
    }

    private func switchPaneInPreviewIfRequested() async {
        #if DEBUG
        guard AppEnvironment.isPreview,
              let raw = ProcessInfo.processInfo.environment["FF_UI_PANE_SWITCH"],
              let delay = Double(raw), delay > 0 else { return }
        try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
        let all = SettingsPane.allCases
        guard let index = all.firstIndex(of: selection) else { return }
        select(all[(index + 1) % all.count])
        #endif
    }

    private func segment(_ item: SettingsPane) -> some View {
        let isSelected = item == selection
        return Button {
            select(item)
        } label: {
            Text(item.rawValue)

                .ffFont(isSelected ? .settingsBodyStrong : .settingsBody)
                .foregroundStyle(isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .padding(.horizontal, 26)
                .padding(.vertical, 6)
                .frame(minWidth: 76)
                .contentShape(.rect)
                .background {
                    if isSelected { selectedGlass }
                }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("settings-nav-" + item.rawValue)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])

        .onMoveCommand { direction in
            if direction == .left { step(-1) } else if direction == .right { step(1) }
        }
    }

    private func step(_ delta: Int) {
        let all = SettingsPane.allCases
        guard let index = all.firstIndex(of: selection) else { return }
        let next = index + delta
        guard all.indices.contains(next) else { return }
        select(all[next])
    }

    @ViewBuilder private var selectedGlass: some View {
        let shape = RoundedRectangle(cornerRadius: SearchModuleLayout.segmentRadius, style: .continuous)
        #if compiler(>=6.2)
        if #available(macOS 26.0, *), usesGlass {
            shape
                .fill(.clear)
                .glassEffect(.regular, in: .rect(cornerRadius: SearchModuleLayout.segmentRadius))
                .overlay { shape.fill(Color.white.opacity(isDark ? 0.13 : 0.55)) }
                .overlay { shape.strokeBorder(pillStroke, lineWidth: 0.5) }
                .matchedGeometryEffect(id: "settings-pane-indicator", in: indicator)
        } else {
            fallbackIndicator(shape)
        }
        #else
        fallbackIndicator(shape)
        #endif
    }

    private func fallbackIndicator(_ shape: RoundedRectangle) -> some View {
        shape
            .fill(Color(nsColor: .controlBackgroundColor))
            .overlay { shape.strokeBorder(pillStroke, lineWidth: 0.5) }
            .matchedGeometryEffect(id: "settings-pane-indicator", in: indicator)
    }

    @ViewBuilder private var track: some View {
        let capsule = Capsule(style: .continuous)
        #if compiler(>=6.2)
        if #available(macOS 26.0, *), usesGlass {
            capsule
                .fill(.clear)
                .glassEffect(.regular, in: .capsule)
                .overlay { capsule.fill(isDark ? Color.white.opacity(0.05) : Color.black.opacity(0.03)) }
        } else {
            capsule.fill(.ultraThinMaterial)
        }
        #else
        capsule.fill(.ultraThinMaterial)
        #endif
    }

    private var isDark: Bool { scheme == .dark }

    private var usesGlass: Bool { SettingsGlass.isAvailable(reduceTransparency: reduceTransparency) }

    private var borderColor: Color {
        isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.06)
    }

    private var pillStroke: Color {
        isDark ? Color.white.opacity(0.12) : Color.black.opacity(0.05)
    }

    private func select(_ next: SettingsPane) {
        guard next != selection else { return }
        selection = next
    }
}

struct SettingsOverlayScrollers: NSViewRepresentable {
    final class Coordinator {
        var didApply = false
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        schedule(view, context: context)
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        schedule(view, context: context)
    }

    private func schedule(_ view: NSView, context: Context) {
        guard !context.coordinator.didApply else { return }
        Task { @MainActor in
            if Self.apply(from: view) { context.coordinator.didApply = true }
        }
    }

    private static func apply(from view: NSView) -> Bool {
        guard let root = view.window?.contentView else { return false }
        apply(in: root)
        return true
    }

    private static func apply(in view: NSView) {
        if let scrollView = view as? NSScrollView, scrollView.scrollerStyle != .overlay {
            scrollView.scrollerStyle = .overlay
        }
        for subview in view.subviews { apply(in: subview) }
    }
}
