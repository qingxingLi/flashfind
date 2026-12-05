import SwiftUI
import FlashFindCore

struct SearchResultsSidebar: View {
    let entries: [SearchSidebar.Entry]
    let selectedID: String?
    let style: SearchGlassStyle
    let select: (Int) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var selectionNamespace
    @State private var hoveredID: String?

    var body: some View {
        ScrollView(.vertical) {
            VStack(spacing: 2) {
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                    row(entry, index: index)
                }
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 8)
        }
        .scrollIndicators(.never)
        .frame(width: SearchModuleLayout.sidebarWidth)
        .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.84),
                   value: selectedID)
    }

    private var subtitleRows: [Bool] { SearchSidebar.subtitleRows(entries) }

    private func row(_ entry: SearchSidebar.Entry, index: Int) -> some View {
        let selected = entry.id == selectedID
        let showsSubtitle = subtitleRows.indices.contains(index) && subtitleRows[index]
        return Button { select(index) } label: {
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.title)
                    .ffFont(selected ? .sidebarTitleSelected : .sidebarTitle)
                    .lineLimit(1)
                if showsSubtitle, let subtitle = entry.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .ffFont(.sidebarSubtitle)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .frame(height: SearchModuleLayout.sidebarRowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background {
            if selected {
                SearchSegmentLens(style: style)
                    .matchedGeometryEffect(id: "search-sidebar-selection", in: selectionNamespace)
            } else if hoveredID == entry.id {
                RoundedRectangle(cornerRadius: SearchModuleLayout.segmentRadius, style: .continuous)
                    .fill(.primary.opacity(0.05))
            }
        }
        .onHover { inside in hoveredID = inside ? entry.id : (hoveredID == entry.id ? nil : hoveredID) }
        .accessibilityLabel(entry.subtitle.map { "\(entry.title)，\($0)" } ?? entry.title)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .help(entry.subtitle.map { "\(entry.title) · \($0)" } ?? entry.title)
    }
}
