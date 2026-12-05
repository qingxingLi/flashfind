import AppKit
import QuickLook
import FlashFindCore

@MainActor
final class ResultActionController: ObservableObject {

    struct Failure: Identifiable {
        let id = UUID()
        let message: String

        var smbURL: String? = nil
    }

    @Published var failure: Failure?

    var resolveRow: (SearchResult) -> SearchResult? = { _ in nil }

    var fileURL: (SearchResult) async throws -> URL = { _ in
        throw FlashFindError.message("尚未就绪")
    }

    var fileURLWithoutMounting: (SearchResult) throws -> URL = { _ in
        throw FlashFindError.message("尚未就绪")
    }
    var preferredOpenTarget: (SearchResult) async throws -> SearchOpenTarget = { _ in
        throw FlashFindError.message("尚未就绪")
    }

    var onStatus: (String) -> Void = { _ in }

    var onHidePanel: () -> Void = {}

    var onWebFallback: (SearchResult) -> Void = { _ in }

    var downloadToTemp: (SearchResult) async throws -> URL = { _ in
        throw FlashFindError.message("这个来源暂不支持下载")
    }

    func open(_ result: SearchResult, reveal: Bool = false,
              resolve: ((SearchResult) -> SearchResult?)? = nil) {
        guard !AppEnvironment.isPreview else { onStatus("UI 预览 · 文件操作已隔离"); return }
        let resolveRow = resolve ?? self.resolveRow
        guard let row = resolveRow(result) else {
            onStatus("搜索或权限已变化，请重新选择结果"); return
        }
        onStatus("正在检查打开位置…")
        Task {
            do {
                let target = try await preferredOpenTarget(row)
                guard resolveRow(row) != nil else {
                    onStatus("搜索或权限已变化，请重新选择结果"); return
                }
                if case .webURL(let url) = target {
                    onWebFallback(row)
                    guard !reveal else {
                        onStatus("此文件没有可用的本机挂载路径，请直接打开以使用浏览器"); return
                    }
                    if NSWorkspace.shared.open(url) {
                        onStatus(""); onHidePanel()
                    } else {
                        onStatus("系统没有可用的浏览器打开这个链接")
                    }
                    return
                }
                guard case .mountedFile(let url) = target else {
                    throw FlashFindError.message("没有可用的打开位置，请重新搜索")
                }

                if reveal {

                    FileViewerRevealer.reveal(url) { succeeded in
                        if succeeded {
                            self.onStatus("")
                            self.onHidePanel()
                        } else {
                            self.onStatus("系统无法打开此文件所在文件夹")
                        }
                    }
                } else {

                    FileViewerRevealer.open(url, itemKind: row.kind) { succeeded in
                        if succeeded {

                            self.onStatus("")
                            self.onHidePanel()
                        } else {
                            self.onStatus("系统无法打开此文件，请检查文件权限和关联应用")
                        }
                    }
                }
            } catch {
                let banner = OpenFailureText.banner(error)
                failure = Failure(message: banner.message, smbURL: banner.smbURL)
                onStatus("")
            }
        }
    }

    func downloadAndOpen(_ result: SearchResult) {
        guard !AppEnvironment.isPreview else { onStatus("UI 预览 · 文件操作已隔离"); return }
        guard let row = resolveRow(result) else {
            onStatus("搜索或权限已变化，请重新选择结果"); return
        }
        onStatus("正在从 NAS 下载…")
        Task {
            do {
                let url = try await downloadToTemp(row)
                onStatus("")
                if NSWorkspace.shared.open(url) {
                    onHidePanel()
                } else {
                    onStatus("系统无法打开此文件，请检查文件权限和关联应用")
                }
            } catch {
                failure = Failure(message: OpenFailureText.banner(error).message)
                onStatus("")
            }
        }
    }

    func downloadToFolder(_ result: SearchResult) {
        guard !AppEnvironment.isPreview else { onStatus("UI 预览 · 文件操作已隔离"); return }
        guard let row = resolveRow(result) else {
            onStatus("搜索或权限已变化，请重新选择结果"); return
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = row.name

        guard panel.runModal() == .OK, let dest = panel.url else { return }
        onStatus("正在从 NAS 下载…")
        Task {
            do {
                let local = try await downloadToTemp(row)
                let fm = FileManager.default

                let staging = dest.deletingLastPathComponent().appendingPathComponent(
                    ".\(dest.lastPathComponent).ffdl-\(UUID().uuidString.prefix(8))")
                try fm.copyItem(at: local, to: staging)
                do {
                    if fm.fileExists(atPath: dest.path) {
                        _ = try fm.replaceItemAt(dest, withItemAt: staging)
                    } else {
                        try fm.moveItem(at: staging, to: dest)
                    }
                } catch {

                    try? fm.removeItem(at: staging)
                    throw error
                }
                onStatus("")

                FileViewerRevealer.reveal(dest) { succeeded in
                    if succeeded {
                        self.onHidePanel()
                    } else {
                        self.onStatus("下载完成，但系统无法打开所在文件夹")
                    }
                }
            } catch {
                failure = Failure(message: OpenFailureText.banner(error).message)
                onStatus("")
            }
        }
    }

    func quickLook(_ result: SearchResult, resolve: ((SearchResult) -> SearchResult?)? = nil) {
        guard !AppEnvironment.isPreview else { onStatus("UI 预览 · 文件操作已隔离"); return }
        let resolveRow = resolve ?? self.resolveRow
        guard let row = resolveRow(result) else {
            onStatus("搜索或权限已变化，请重新选择结果"); return
        }
        if case .webURL = row.openTarget {

            onStatus("这个来源的文件在网页上，无法快速查看；按 Return 用浏览器打开")
            return
        }
        Task {
            do {
                let url = try await fileURL(row)
                guard FileManager.default.fileExists(atPath: url.path) else {
                    throw FlashFindError.message("文件可能已被移动或删除。")
                }
                QuickLookPreview.present(url)
            } catch {
                onStatus(OpenFailureText.describe(error))
            }
        }
    }

    func copyWebLink(_ result: SearchResult, resolve: ((SearchResult) -> SearchResult?)? = nil) {
        let resolveRow = resolve ?? self.resolveRow
        guard !AppEnvironment.isPreview, let row = resolveRow(result) else { return }
        guard case .webURL(let url) = row.openTarget else {
            onStatus("这条结果没有网页链接")
            return
        }
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(url.absoluteString, forType: .string)
        onStatus("已复制网页链接")
    }

    func copyPath(_ result: SearchResult, resolve: ((SearchResult) -> SearchResult?)? = nil) {
        let resolveRow = resolve ?? self.resolveRow
        guard !AppEnvironment.isPreview, let row = resolveRow(result) else { return }
        if case .webURL = row.openTarget {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(row.relativePath, forType: .string)
            onStatus("已复制站点内路径（要在浏览器打开请用「复制网页链接」）")
            return
        }
        let text = (try? fileURLWithoutMounting(row).path) ?? row.relativePath
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func copyName(_ result: SearchResult, resolve: ((SearchResult) -> SearchResult?)? = nil) {
        guard !AppEnvironment.isPreview else { return }
        let resolveRow = resolve ?? self.resolveRow
        guard let row = resolveRow(result) else {
            onStatus("搜索或权限已变化，请重新选择结果"); return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(row.name, forType: .string)
    }

    func retryOpen(_ row: SearchResult?) {
        guard let row else { return }
        failure = nil
        open(row)
    }

    func connectInFinder(_ smbURL: String) {
        guard !AppEnvironment.isPreview, let url = URL(string: smbURL) else { return }
        if NSWorkspace.shared.open(url) {
            failure = Failure(message: "已请访达发起连接。完成登录后点「重试」即可打开文件。",
                              smbURL: smbURL)
        } else {
            onStatus("无法请访达发起连接，请手动在访达里连接服务器")
        }
    }
}
