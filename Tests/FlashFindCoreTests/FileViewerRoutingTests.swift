import XCTest
@testable import FlashFindCore

final class FileViewerRoutingTests: XCTestCase {
    private let file = URL(fileURLWithPath: "/Volumes/共享/目录/报告.pdf")
    private let parent = URL(fileURLWithPath: "/Volumes/共享/目录", isDirectory: true)
    private let finder = "com.apple.finder"
    private let pathFinder = "com.cocoatech.PathFinder"
    private let forkLift = "com.binarynights.ForkLift-3"

    func testNoThirdPartyEvidenceKeepsFinderRevealAndSelection() {
        XCTAssertEqual(FileViewerRouting.route(for: file, preferredViewer: nil, folderHandler: nil),
                       .finderReveal(file))
        XCTAssertEqual(FileViewerRouting.route(for: file, preferredViewer: nil, folderHandler: finder),
                       .finderReveal(file))
        XCTAssertEqual(FileViewerRouting.route(for: file, preferredViewer: finder, folderHandler: nil),
                       .finderReveal(file))
    }

    func testExplicitFinderPreferenceWinsOverThirdPartyHandler() {
        XCTAssertEqual(FileViewerRouting.route(for: file, preferredViewer: finder, folderHandler: pathFinder),
                       .finderReveal(file))
    }

    func testPathFinderPreferenceOpensTheParentFolder() {
        XCTAssertEqual(FileViewerRouting.route(for: file, preferredViewer: pathFinder, folderHandler: finder),
                       .openParentFolder(parent, appBundleIdentifier: pathFinder))
    }

    func testLaunchServicesHandlerAloneIsEnough() {
        XCTAssertEqual(FileViewerRouting.route(for: file, preferredViewer: nil, folderHandler: forkLift),
                       .openParentFolder(parent, appBundleIdentifier: forkLift))
    }

    func testBlankPreferencesAreNotEvidenceOfAThirdPartyViewer() {
        for blank in ["", "   ", "\n\t "] {
            XCTAssertEqual(FileViewerRouting.route(for: file, preferredViewer: blank, folderHandler: nil),
                           .finderReveal(file))
        }
    }

    func testPreferenceIsTrimmedBeforeUse() {
        XCTAssertEqual(FileViewerRouting.route(for: file, preferredViewer: "  \(pathFinder)  ", folderHandler: nil),
                       .openParentFolder(parent, appBundleIdentifier: pathFinder))
        XCTAssertEqual(FileViewerRouting.route(for: file, preferredViewer: nil, folderHandler: " \(forkLift)\n"),
                       .openParentFolder(parent, appBundleIdentifier: forkLift))
    }

    func testThirdPartyRouteUsesParentFolderNotTheFile() {
        guard case .openParentFolder(let url, _) = FileViewerRouting.route(
            for: file, preferredViewer: pathFinder, folderHandler: nil) else {
            return XCTFail("应走第三方分支")
        }
        XCTAssertEqual(url.path, parent.path)
        XCTAssertNotEqual(url.path, file.path)
    }

    func testFinderIdentifierIsTheRealBundleIdentifier() {
        XCTAssertEqual(FileViewerRouting.finderBundleIdentifier, "com.apple.finder")
    }

    private let folder = URL(fileURLWithPath: "/Volumes/共享/目录/子目录", isDirectory: true)

    func testDoubleClickingAFolderUsesThePreferredViewer() {
        XCTAssertEqual(FileViewerRouting.openingRoute(for: folder, itemKind: "directory",
                                                      preferredViewer: pathFinder, folderHandler: finder),
                       .preferredViewer(folder, appBundleIdentifier: pathFinder))
    }

    func testDoubleClickingAFolderHonorsLaunchServicesHandlerAlone() {
        XCTAssertEqual(FileViewerRouting.openingRoute(for: folder, itemKind: "directory",
                                                      preferredViewer: nil, folderHandler: forkLift),
                       .preferredViewer(folder, appBundleIdentifier: forkLift))
    }

    func testDoubleClickingARegularFileKeepsItsDefaultApplication() {
        XCTAssertEqual(FileViewerRouting.openingRoute(for: file, itemKind: "file",
                                                      preferredViewer: pathFinder, folderHandler: finder),
                       .systemDefault(file))
        let appURL = URL(fileURLWithPath: "/Applications/Safari.app", isDirectory: false)
        XCTAssertEqual(FileViewerRouting.openingRoute(for: appURL, itemKind: "app",
                                                      preferredViewer: pathFinder, folderHandler: finder),
                       .systemDefault(appURL))
    }

    func testFinderUsersDoubleClickIsUnchanged() {
        for (preferred, handler) in [(String?.none, String?.none),
                                    (finder, String?.none),
                                    (String?.none, finder),
                                    (finder, pathFinder),
                                    ("", nil)] {
            XCTAssertEqual(FileViewerRouting.openingRoute(for: folder, itemKind: "directory",
                                                          preferredViewer: preferred, folderHandler: handler),
                           .systemDefault(folder))
        }
    }

    func testExplicitFinderPreferenceWinsForDoubleClickToo() {
        XCTAssertEqual(FileViewerRouting.openingRoute(for: folder, itemKind: "directory",
                                                      preferredViewer: finder, folderHandler: forkLift),
                       .systemDefault(folder))
    }

    func testDirectoryURLShapeIsEnoughWhenKindIsMissing() {
        XCTAssertEqual(FileViewerRouting.openingRoute(for: folder, itemKind: nil,
                                                      preferredViewer: pathFinder, folderHandler: finder),
                       .preferredViewer(folder, appBundleIdentifier: pathFinder))
        XCTAssertEqual(FileViewerRouting.openingRoute(for: file, itemKind: nil,
                                                      preferredViewer: pathFinder, folderHandler: finder),
                       .systemDefault(file))
    }

    func testOpeningRoutePreferenceIsTrimmed() {
        XCTAssertEqual(FileViewerRouting.openingRoute(for: folder, itemKind: " directory ",
                                                      preferredViewer: "  \(pathFinder)  ", folderHandler: nil),
                       .preferredViewer(folder, appBundleIdentifier: pathFinder))
    }

    func testBothChainsShareTheSamePreferenceDecision() {
        let pairs: [(String?, String?)] = [(nil, nil), (finder, nil), (pathFinder, finder),
                                            (finder, forkLift), (nil, forkLift), ("  ", nil)]
        for (preferred, handler) in pairs {
            let viewer = FileViewerRouting.preferredViewerBundleIdentifier(
                preferredViewer: preferred, folderHandler: handler)
            let reveal = FileViewerRouting.route(for: file, preferredViewer: preferred,
                                                 folderHandler: handler)
            let opening = FileViewerRouting.openingRoute(for: folder, itemKind: "directory",
                                                         preferredViewer: preferred, folderHandler: handler)
            switch (viewer, reveal, opening) {
            case (nil, .finderReveal, .systemDefault):
                break
            case (let id?, .openParentFolder(_, let revealID), .preferredViewer(_, let openID)):
                XCTAssertEqual(id, revealID)
                XCTAssertEqual(id, openID)
            default:
                XCTFail("两条链的偏好判定不一致：preferred=\(String(describing: preferred)), handler=\(String(describing: handler))")
            }
        }
    }
}
