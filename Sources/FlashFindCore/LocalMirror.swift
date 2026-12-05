import Foundation

public enum LocalMirror {
    public static func copyToTemporaryDirectory(_ source: URL,
                                                prefix: String = "flashfind-download-") throws -> URL {
        let fm = FileManager.default
        guard fm.fileExists(atPath: source.path) else {
            throw FlashFindError.message("文件可能已被移动或删除，请重新搜索")
        }
        let name = source.lastPathComponent
        guard !name.isEmpty, name != "/" else {
            throw FlashFindError.message("这个位置没有可下载的文件名")
        }
        let workDirectory = fm.temporaryDirectory.appendingPathComponent(prefix + UUID().uuidString)
        try fm.createDirectory(at: workDirectory, withIntermediateDirectories: true)
        let destination = workDirectory.appendingPathComponent(name)
        do {
            try fm.copyItem(at: source, to: destination)
            return destination
        } catch {
            try? fm.removeItem(at: workDirectory)
            throw FlashFindError.message("下载没有完成：\(error.localizedDescription)")
        }
    }
}
