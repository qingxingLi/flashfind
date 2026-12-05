import Foundation

public enum SearchTypeBar {

    public static let allID = "type:all"

    public struct Entry: Hashable, Sendable, Identifiable {
        public let id: String
        public let title: String
        public let fileType: SearchFileTypeCatalog.FileType?

        public init(id: String, title: String, fileType: SearchFileTypeCatalog.FileType?) {
            self.id = id
            self.title = title
            self.fileType = fileType
        }

        public var isAll: Bool { fileType == nil }
    }

    public static let entries: [Entry] =
        [Entry(id: allID, title: "全部", fileType: nil)]
        + SearchFileTypeCatalog.all.map { type in
            Entry(id: type.id, title: type.title, fileType: type)
        }

    public static func selectedID(for fileType: SearchFileTypeCatalog.FileType?) -> String {
        guard let fileType else { return allID }
        return entries.contains(where: { $0.fileType == fileType }) ? fileType.id : allID
    }

    public static func fileType(for id: String) -> SearchFileTypeCatalog.FileType? {
        entries.first { $0.id == id }?.fileType
    }
}
