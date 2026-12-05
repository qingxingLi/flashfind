import XCTest
@testable import FlashFindCore

final class SearchTypeBarTests: XCTestCase {

    func testAllComesFirstAndIsTheDefault() {
        XCTAssertEqual(SearchTypeBar.entries.first?.title, "全部", "「全部」必须排在最前")
        XCTAssertTrue(SearchTypeBar.entries.first?.isAll == true)
        XCTAssertEqual(SearchTypeBar.selectedID(for: nil), SearchTypeBar.allID,
                       "没限定类型时选中的就是「全部」")
    }

    func testEntriesMirrorTheTypeCatalogInOrder() {
        let catalog = SearchFileTypeCatalog.all
        XCTAssertEqual(SearchTypeBar.entries.count, catalog.count + 1, "「全部」+ 类型目录的每一条")
        for (index, type) in catalog.enumerated() {
            let entry = SearchTypeBar.entries[index + 1]
            XCTAssertEqual(entry.id, type.id, "第 \(index + 2) 段必须对应目录里的 \(type.title)")
            XCTAssertEqual(entry.title, type.title)
            XCTAssertEqual(entry.fileType, type)
        }
    }

    func testSegmentIDsAreUnique() {
        let ids = SearchTypeBar.entries.map(\.id)
        XCTAssertEqual(ids.count, Set(ids).count, "类型条上有重复 id：\(ids)")
    }

    func testSelectedIDFollowsTheLimitedType() {
        XCTAssertEqual(SearchTypeBar.selectedID(for: SearchFileTypeCatalog.all[0]), "type:pdf")
        XCTAssertEqual(SearchTypeBar.selectedID(for: SearchFileTypeCatalog.all[3]), "type:ppt")
        XCTAssertEqual(SearchTypeBar.selectedID(for: nil), SearchTypeBar.allID)
    }

    func testUnknownTypeFallsBackToAll() {
        let stranger = SearchFileTypeCatalog.FileType(id: "type:unknown", title: "未知", formatWord: "unknown")
        XCTAssertEqual(SearchTypeBar.selectedID(for: stranger), SearchTypeBar.allID)
    }

    func testFileTypeForSegmentID() {
        XCTAssertNil(SearchTypeBar.fileType(for: SearchTypeBar.allID), "「全部」= 清掉类型限定")
        XCTAssertEqual(SearchTypeBar.fileType(for: "type:word")?.formatWord, "doc",
                       "★ 显示名是 word，交给解析器的格式词是 doc——这层换算不许在视图里再写一遍")
        XCTAssertNil(SearchTypeBar.fileType(for: "type:nope"))
    }
}
