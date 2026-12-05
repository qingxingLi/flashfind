import XCTest
@testable import FlashFindCore

final class AuthorizeAccessoryLayoutTests: XCTestCase {
    func testTwoRequiredThreeOptionalStaysInsideContainer() throws {
        let frames = AuthorizeAccessoryLayout.frames(requiredCount: 2, optionalCount: 3)
        let height = frames.containerSize.height

        let note = try XCTUnwrap(frames.note)
        XCTAssertLessThanOrEqual(note.maxY, height, "说明框顶边不能超出容器顶")
        XCTAssertGreaterThanOrEqual(note.minY, 0)
        XCTAssertGreaterThanOrEqual(frames.field.minY, 0, "输入框底边不能低于容器底")
        XCTAssertLessThanOrEqual(frames.openButton.maxY, height)
        XCTAssertEqual(frames.optionalBoxes.count, 3)

        let lowestBox = try XCTUnwrap(frames.optionalBoxes.map(\.maxY).max())
        XCTAssertGreaterThanOrEqual(note.minY, lowestBox, "说明框不能压住可选项")
        XCTAssertLessThanOrEqual(frames.field.maxY, lowestBox)

        for (index, box) in frames.optionalBoxes.enumerated() where index > 0 {
            XCTAssertEqual(frames.optionalBoxes[index - 1].minY - box.minY,
                           AuthorizeAccessoryLayout.checkboxPitch)
        }
    }

    func testOptionalOnlyLayoutStillFits() {
        let frames = AuthorizeAccessoryLayout.frames(requiredCount: 0, optionalCount: 3)
        XCTAssertNil(frames.note)
        XCTAssertGreaterThanOrEqual(frames.field.minY, 0)
        XCTAssertLessThanOrEqual(frames.openButton.maxY, frames.containerSize.height)
        XCTAssertGreaterThanOrEqual(frames.optionalBoxes.first!.maxY, frames.field.maxY)
    }

    func testRequiredOnlyLayoutTightensContainer() throws {
        let frames = AuthorizeAccessoryLayout.frames(requiredCount: 2, optionalCount: 0)
        let note = try XCTUnwrap(frames.note)
        XCTAssertEqual(frames.containerSize.height,
                       AuthorizeAccessoryLayout.topPadding
                        + note.height
                        + AuthorizeAccessoryLayout.noteGap
                        + AuthorizeAccessoryLayout.inputRowHeight)
        XCTAssertLessThanOrEqual(note.maxY, frames.containerSize.height)
        XCTAssertGreaterThan(note.minY, frames.field.maxY)
    }

    func testEmptyScopesLayoutKeepsInputRowVisible() {
        let frames = AuthorizeAccessoryLayout.frames(requiredCount: 0, optionalCount: 0)
        XCTAssertNil(frames.note)
        XCTAssertTrue(frames.optionalBoxes.isEmpty)
        XCTAssertEqual(frames.containerSize.height,
                       AuthorizeAccessoryLayout.topPadding + AuthorizeAccessoryLayout.inputRowHeight)
        XCTAssertGreaterThanOrEqual(frames.field.minY, 0)
        XCTAssertLessThanOrEqual(frames.openButton.maxY, frames.containerSize.height)
    }
}
