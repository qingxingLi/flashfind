import SwiftUI
import FlashFindCore

struct SearchFieldModule: View {
    @Binding var query: String
    let focused: FocusState<Bool>.Binding
    let searching: Bool
    let submit: () -> Void

    let research: () -> Void

    let openSettings: () -> Void

    let showsHint: Bool
    let hintLines: [String]
    let hintHeight: CGFloat

    let style: SearchGlassStyle

    let history: [String]
    let applyHistory: (String) -> Void
    let removeHistory: (String) -> Void
    let clearHistory: () -> Void

    @State private var showsHistory = false

    static func height(showsHint: Bool, hintHeight: CGFloat) -> CGFloat {
        SearchLayout.searchHeight + (showsHint ? hintHeight : 0)
    }

    var body: some View {
        VStack(spacing: 0) {
            row
            if showsHint {
                HStack(spacing: 14) {
                    ForEach(hintLines, id: \.self) { line in
                        Text(line).ffFont(.fieldHint).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, SearchModuleLayout.fieldInset)
                .frame(height: hintHeight)
                .accessibilityIdentifier("search-hint-guide")
            }
        }

        .searchModuleSurface(style)
        .frame(height: Self.height(showsHint: showsHint, hintHeight: hintHeight))
    }

    private var historyPopover: some View {
        HistoryPopoverContent(history: history,
                              applyHistory: { text in
                                  applyHistory(text)
                                  showsHistory = false
                              },
                              removeHistory: removeHistory,
                              clearHistory: {
                                  clearHistory()
                                  showsHistory = false
                              })
    }

    private var row: some View {
        HStack(spacing: 14) {

            Button(action: openSettings) {
                Image(nsImage: StatusIcon.searchFieldGlyph())
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("打开设置")
            .accessibilityLabel("打开设置")

            TextField("闪寻", text: $query)
                .textFieldStyle(.plain).ffFont(.searchField)
                .focused(focused).onSubmit(submit)
                .accessibilityLabel("搜索文件与文件夹")
            if searching { ProgressView().controlSize(.small).accessibilityLabel("正在搜索") }
            if !query.isEmpty {
                Button { query = ""; focused.wrappedValue = true } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).help("清除搜索").accessibilityLabel("清除搜索")
            }
            if !history.isEmpty {
                Button { showsHistory.toggle() } label: {
                    Image(systemName: "clock.arrow.circlepath").font(.system(size: 15))
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .help("最近搜索").accessibilityLabel("最近搜索")
                .accessibilityIdentifier("search-history-button")
                .popover(isPresented: $showsHistory, arrowEdge: .bottom) { historyPopover }
            }

            Button(action: research) {
                Image(systemName: "arrow.clockwise").font(.system(size: 17))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(.secondary)

            .disabled(ResearchButtonDecision.isDisabled(keyword: query))
            .help("重新搜索").accessibilityLabel("重新搜索")
        }
        .padding(.horizontal, SearchModuleLayout.fieldInset)
        .frame(height: SearchLayout.searchHeight)
    }
}

private struct HistoryPopoverContent: View {
    let history: [String]
    let applyHistory: (String) -> Void
    let removeHistory: (String) -> Void
    let clearHistory: () -> Void

    private static let rowHeight: CGFloat = 26
    private static let maxVisibleRows = 8

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text("最近搜索").ffFont(.settingsBody)
                Spacer(minLength: 0)
                Button("清空", action: clearHistory)
                    .buttonStyle(.plain)
                    .ffFont(.settingsCaption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("search-history-clear")
            }
            .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 6)

            Divider()

            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(history, id: \.self) { text in
                        historyRow(text)
                    }
                }
            }
            .frame(height: CGFloat(max(1, min(history.count, Self.maxVisibleRows))) * Self.rowHeight)
            .help("点一条重新搜索，× 删掉它")
        }
        .frame(width: 300)
        .accessibilityIdentifier("search-history-popover")
    }

    private func historyRow(_ text: String) -> some View {
        HStack(spacing: 6) {
            Button { applyHistory(text) } label: {
                Text(text).ffFont(.settingsBody)
                    .lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("用「\(text)」重新搜索")
            Button { removeHistory(text) } label: {
                Image(systemName: "xmark").font(.system(size: 9, weight: .semibold))
                    .frame(width: 18, height: 18).contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(.tertiary)
            .accessibilityLabel("删除「\(text)」")
        }
        .padding(.horizontal, 12)
        .frame(height: Self.rowHeight)
    }
}
