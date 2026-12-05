import SwiftUI
import FlashFindCore

struct SearchStateView: View {
    let symbol: String
    let title: String
    let detail: String
    var loading = false
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if loading { ProgressView().controlSize(.small).padding(.top, 3) }
            else { Image(systemName: symbol).font(.system(size: 19)).foregroundStyle(.secondary).padding(.top, 2) }
            VStack(alignment: .leading, spacing: 4) {
                Text(title).ffFont(.stateTitle)
                Text(detail).ffFont(.stateDetail).foregroundStyle(.secondary).lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true).help(detail)
            }
            Spacer(minLength: 0)
        }.padding(.horizontal, 22).padding(.vertical, 18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
    }
}

struct SearchStatusBar: View {
    let message: String
    let count: Int
    var total: Int = 0
    let updating: Bool
    var warnings: [String] = []
    var canShowMore: Bool = false
    var showMore: (() -> Void)? = nil
    var configureSources: (() -> Void)? = nil
    var remoteSearchPending = false
    var searchRemote: (() -> Void)? = nil
    @State private var showWarnings = false
    private var truncated: Bool { total > count && count > 0 }
    var body: some View {
        HStack(spacing: 12) {
            Text(message.isEmpty ? "↑↓ 选择   Space 预览   ↵ 打开   ⌘↵ Finder   esc 隐藏" : message)
                .lineLimit(1).truncationMode(.middle).help(message)
            Spacer(minLength: 8)
            if !warnings.isEmpty {
                Button { showWarnings = true } label: {
                    Label("\(warnings.count) 项提示", systemImage: "exclamationmark.circle")
                }.buttonStyle(.plain).fixedSize().help("查看全部搜索提示")
                    .popover(isPresented: $showWarnings) {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("搜索提示").ffFont(.sectionHeader)
                                if let configureSources { Button("打开搜索来源设置", action: configureSources) }
                                ForEach(Array(warnings.enumerated()), id: \.offset) { _, warning in
                                    Text(warning).ffFont(.stateDetail).textSelection(.enabled)
                                }
                            }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
                        }.frame(width: 360).frame(maxHeight: 260)
                    }
            }
            if !updating, remoteSearchPending, let searchRemote {
                Button(action: searchRemote) { Text(RemoteSearchPrompt.statusTitle) }
                    .buttonStyle(.plain).foregroundStyle(.tint).fixedSize()
                    .accessibilityIdentifier("search-remote-button")
            }
            Text(updating ? "搜索中…" : (truncated ? "\(count) / \(total) 项" : "\(count) 项"))
                .monospacedDigit().fixedSize()
                .help(truncated ? (SearchResultLimit.caption(totalMatched: total, shown: count) ?? "") : "")
            if canShowMore, let showMore {
                Button(action: showMore) {
                    Text(SearchResultLimit.continueTitle)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
                .fixedSize()
                .help(SearchResultLimit.continueHelp(remaining: max(0, total - count)))
                .accessibilityIdentifier("search-continue-button")
            }
        }.ffFont(.statusBar).foregroundStyle(.secondary)
            .padding(.horizontal, 22).frame(height: 32)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(truncated
                ? "已显示 \(count) 条，共 \(total) 条匹配"
                : "\(count) 项")
    }
}

struct OpenFailureBanner: View {
    let failure: AppModel.OpenFailure
    let onRetry: () -> Void
    var onConnectInFinder: (() -> Void)? = nil
    let onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 3) {
                Text("无法打开文件").ffFont(.bannerTitle)
                Text(failure.message).ffFont(.stateDetail).foregroundStyle(.secondary)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true).help(failure.message)
            }
            Spacer(minLength: 8)
            HStack(spacing: 8) {
                if let onConnectInFinder {
                    Button("在访达中连接", action: onConnectInFinder)
                        .controlSize(.small).help("用访达连接共享后再重试")
                }
                Button("重试", action: onRetry).controlSize(.small)
                Button("知道了", action: onDismiss).controlSize(.small)
            }
        }
        .padding(.horizontal, 22)
        .frame(height: SearchLayout.openFailureBannerHeight)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.96))
        .overlay(alignment: .top) { Divider() }
    }
}
