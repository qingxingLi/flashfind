import XCTest
@testable import FlashFindCore

final class LocalSearchScopeTests: XCTestCase {

    private let folders = [URL(fileURLWithPath: "/Users/example/Documents"),
                           URL(fileURLWithPath: "/Users/example/Downloads")]

    func testAssemblyKeepsModeFoldersAndContentTogether() {
        let scope = LocalSearchScope.assemble(folders: folders, mode: .selectedFolders,
                                              includeContent: true)
        XCTAssertEqual(scope.folders, folders)
        XCTAssertEqual(scope.mode, .selectedFolders)
        XCTAssertTrue(scope.includeContent)
        XCTAssertTrue(scope.usesFolders)
        XCTAssertFalse(scope.isDegraded)
    }

    func testSpotlightModeKeepsLeftoverFoldersButDoesNotUseThem() {
        let scope = LocalSearchScope.assemble(folders: folders, mode: .spotlight,
                                              includeContent: false)
        XCTAssertEqual(scope.folders, folders, "切换方式不清空文件夹，切回去还要用")
        XCTAssertFalse(scope.usesFolders, "Spotlight 模式下 folders 只是留着，不能当成还在文件夹模式")
        XCTAssertFalse(scope.isDegraded)
    }

    func testSelectedFoldersWithNoFoldersIsDegraded() {
        let scope = LocalSearchScope.assemble(folders: [], mode: .selectedFolders,
                                              includeContent: false)
        XCTAssertTrue(scope.usesFolders)
        XCTAssertTrue(scope.isDegraded)
    }

    func testSpotlightWithNoFoldersIsNotDegraded() {
        let scope = LocalSearchScope.assemble(folders: [], mode: .spotlight,
                                              includeContent: false)
        XCTAssertFalse(scope.isDegraded)
    }

    func testIncludeContentPassesThrough() {
        XCTAssertTrue(LocalSearchScope.assemble(folders: [], mode: .spotlight,
                                               includeContent: true).includeContent)
        XCTAssertFalse(LocalSearchScope.assemble(folders: [], mode: .spotlight,
                                                includeContent: false).includeContent)
    }
}
