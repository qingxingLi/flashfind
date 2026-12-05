import SwiftUI
import FlashFindCore

struct FFGlassSurface: View {
    var radius: CGFloat = 12

    var body: some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(.clear)
                .glassEffect(.regular, in: .rect(cornerRadius: radius))
        } else {
            fallback
        }
        #else
        fallback
        #endif
    }

    private var fallback: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(.regularMaterial)
    }
}

struct FFSettingsSection<Content: View, Trailing: View>: View {
    let title: String
    var footer: String?
    let trailing: Trailing
    @ViewBuilder var content: () -> Content

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    init(title: String, footer: String? = nil,
         @ViewBuilder trailing: () -> Trailing,
         @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.footer = footer
        self.trailing = trailing()
        self.content = content
    }

    init(title: String, footer: String? = nil, @ViewBuilder content: @escaping () -> Content)
    where Trailing == EmptyView {
        self.title = title
        self.footer = footer
        self.trailing = EmptyView()
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title).ffFont(.sectionHeader).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                trailing
            }
            VStack(alignment: .leading, spacing: 10) { content() }
                .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .background { sectionBackground }
            if let footer {
                Text(footer).ffFont(.footer).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.bottom, 4)
    }

    @ViewBuilder private var sectionBackground: some View {
        let radius = SearchModuleLayout.moduleRadius
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        #if compiler(>=6.2)
        if #available(macOS 26.0, *), SearchGlass.isAvailable, !reduceTransparency {
            shape
                .fill(.clear)
                .glassEffect(.regular, in: .rect(cornerRadius: radius))
                .overlay { shape.strokeBorder(strokeColor, lineWidth: 0.5) }
                .clipShape(shape)
        } else {
            sectionFallback(shape)
        }
        #else
        sectionFallback(shape)
        #endif
    }

    private func sectionFallback(_ shape: RoundedRectangle) -> some View {
        shape
            .fill(.regularMaterial)
            .overlay { shape.strokeBorder(strokeColor, lineWidth: 0.5) }
    }

    private var strokeColor: Color {
        scheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.07)
    }
}

struct FFErrorBanner: View {
    let message: String
    var action: (title: String, run: () -> Void)?
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(message).ffFont(.stateDetail).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if let action {
                Button(action.title, action: action.run).controlSize(.small)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.orange.opacity(0.12)))
    }
}

struct FFPrimaryButton: View {
    let title: String
    var systemImage: String? = nil
    var enabled = true
    let run: () -> Void
    init(_ title: String, systemImage: String? = nil, enabled: Bool = true, action: @escaping () -> Void) {
        self.title = title; self.systemImage = systemImage; self.enabled = enabled; self.run = action
    }
    var body: some View {
        Button(action: run) {
            HStack(spacing: 6) {
                if let systemImage { Image(systemName: systemImage) }
                Text(title)
            }
        }
        .buttonStyle(.borderedProminent).controlSize(.large).disabled(!enabled)
    }
}

struct FFSecondaryButton: View {
    let title: String
    var role: ButtonRole? = nil
    let run: () -> Void
    init(_ title: String, role: ButtonRole? = nil, action: @escaping () -> Void) {
        self.title = title; self.role = role; self.run = action
    }
    var body: some View {
        Button(role: role, action: run) { Text(title) }
            .controlSize(.large)
    }
}
