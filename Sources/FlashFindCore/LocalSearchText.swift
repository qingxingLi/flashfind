import Foundation

public enum LocalSearchText {
    public enum Context: Sendable {
        case preview
        case previewFixture
        case live
    }

    public static func availability(mode: LocalSearchMode, folderCount: Int, context: Context) -> String? {
        switch context {
        case .preview:
            return nil
        case .previewFixture:
            guard mode == .selectedFolders else { return "UI 样例：系统 Spotlight 已关闭" }
            return folderCount == 0 ? "UI 样例：请选择具体文件夹" : nil
        case .live:
            guard mode == .selectedFolders else { return nil }
            guard folderCount > 0 else { return "请选择具体本机文件夹；不会自动扫描全盘" }
            return nil
        }
    }
}
