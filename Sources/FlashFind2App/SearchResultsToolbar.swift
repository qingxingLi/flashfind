import SwiftUI
import FlashFindCore

struct SearchResultsToolbar: View {
    let fileType: SearchFileTypeCatalog.FileType?
    let selectType: (String) -> Void
    let style: SearchGlassStyle
    let canPin: Bool
    var pin: (() -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var segmentNamespace

    private var selectedTypeID: String { SearchTypeBar.selectedID(for: fileType) }

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                ForEach(SearchTypeBar.entries) { entry in
                    segment(entry)
                }
            }
            .padding(.leading, SearchModuleLayout.fieldInset - 8)
            .padding(.trailing, pin == nil ? SearchModuleLayout.fieldInset - 8 : 0)
            .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.84),
                       value: selectedTypeID)

            if let pin {
                Rectangle()
                    .fill(Color(nsColor: .separatorColor).opacity(0.45))
                    .frame(width: 0.5, height: 16)
                    .accessibilityHidden(true)

                Button(action: { pin() }) {
                    Image(systemName: "pin")
                        .font(.system(size: 13))
                        .frame(width: 28, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .disabled(!canPin)
                .help("钉在桌面上（保留这批结果，搜索框可以继续搜下一组）")
                .accessibilityLabel("钉在桌面上")
                .accessibilityIdentifier("search-pin-button")
                .padding(.trailing, SearchModuleLayout.fieldInset - 10)
            }
        }
        .frame(height: SearchModuleLayout.typeBarHeight)
    }

    private func segment(_ entry: SearchTypeBar.Entry) -> some View {
        let selected = entry.id == selectedTypeID
        return Button { selectType(entry.id) } label: {
            Text(entry.title)
                .ffFont(selected ? .segmentLabelSelected : .segmentLabel)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
                .frame(height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(selected ? Color.primary : Color.secondary)
        .background {
            if selected {
                SearchSegmentLens(style: style)
                    .matchedGeometryEffect(id: "search-type-segment", in: segmentNamespace)
            }
        }
        .accessibilityLabel(entry.title)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .help(entry.isAll ? "不限类型" : "只看\(entry.title)")
    }
}
