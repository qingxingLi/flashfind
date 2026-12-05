import SwiftUI
import FlashFindCore

struct ResultContextMenu: View {
    let result: SearchResult
    let pinned: Bool
    let model: AppModel

    var body: some View {
        let items = ResultMenuPlan.items(for: result)
        ForEach(items) { item in
            if ResultMenuPlan.separatorBefore(item, in: items) { Divider() }
            button(item)
        }
    }

    @ViewBuilder private func button(_ item: ResultMenuItem) -> some View {
        switch item {
        case .open:
            Button("打开", systemImage: "arrow.up.forward.square") { open(reveal: false) }
        case .reveal:
            Button("在 Finder 中显示", systemImage: "folder") { open(reveal: true) }
        case .quickLook:
            Button("快速查看", systemImage: "eye") { pinned ? model.quickLookPinned(result) : model.quickLook(result) }
        case .downloadAndOpen:
            Button("下载后打开", systemImage: "arrow.down.circle") { model.downloadAndOpen(result) }
        case .downloadToFolder:
            Button("下载到…", systemImage: "square.and.arrow.down") { model.downloadToFolder(result) }
        case .copyPath:
            Button(result.hasWebOpenTarget ? "复制站点内路径" : "复制路径", systemImage: "doc.on.doc") {
                pinned ? model.copyPinned(result) : model.copy(result)
            }
        case .copyWebLink:
            Button("复制网页链接", systemImage: "link") {
                pinned ? model.copyPinnedWebLink(result) : model.copyWebLink(result)
            }
        case .copyName:
            Button("复制文件名", systemImage: "doc.on.clipboard") { model.copyName(result) }
        }
    }

    private func open(reveal: Bool) {
        pinned ? model.openPinned(result, reveal: reveal) : model.openCurrentResult(result, reveal: reveal)
    }
}
