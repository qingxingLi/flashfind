import XCTest
@testable import FlashFindCore

final class LocalSearchTextTests: XCTestCase {

    func testNoFolderSelectedMustSayItWillNotScanEverything() {
        let text = LocalSearchText.availability(mode: .selectedFolders, folderCount: 0, context: .live)
        XCTAssertEqual(text, "请选择具体本机文件夹；不会自动扫描全盘")
    }

    func testFoldersSelectedStaysQuiet() {
        XCTAssertNil(LocalSearchText.availability(mode: .selectedFolders, folderCount: 3, context: .live),
                     "已选文件夹是正常状态，不该在设置页留一行说明")
    }

    func testSpotlightModeWaitsForSystemProbe() {
        XCTAssertNil(LocalSearchText.availability(mode: .spotlight, folderCount: 0, context: .live))
    }

    func testPreviewDoesNotOverwriteMessage() {
        XCTAssertNil(LocalSearchText.availability(mode: .selectedFolders, folderCount: 2, context: .preview))
        XCTAssertNil(LocalSearchText.availability(mode: .spotlight, folderCount: 0, context: .preview))
    }

    func testPreviewFixtureTellsItIsASample() {
        XCTAssertEqual(LocalSearchText.availability(mode: .spotlight, folderCount: 0, context: .previewFixture),
                       "UI 样例：系统 Spotlight 已关闭")
        XCTAssertEqual(LocalSearchText.availability(mode: .selectedFolders, folderCount: 0, context: .previewFixture),
                       "UI 样例：请选择具体文件夹")
        XCTAssertNil(LocalSearchText.availability(mode: .selectedFolders, folderCount: 2, context: .previewFixture),
                     "样例态与真实运行态一样：选好文件夹就不说话")
    }

    func testPreviewFixtureWordingIsAlwaysMarkedAsSample() {
        for mode in LocalSearchMode.allCases {
            for count in [0, 1, 5] {
                guard let text = LocalSearchText.availability(mode: mode, folderCount: count, context: .previewFixture) else {
                    continue
                }
                XCTAssertTrue(text.hasPrefix("UI 样例"),
                              "样例态文案必须标出是样例，实际得到：\(text)（\(mode)/\(count)）")
            }
        }
    }
}
