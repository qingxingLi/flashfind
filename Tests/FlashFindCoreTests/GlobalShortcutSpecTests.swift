import XCTest
import AppKit
@testable import FlashFindCore

final class GlobalShortcutSpecTests: XCTestCase {

    func testModifierMappingMatchesCocoaDefinitions() {
        XCTAssertEqual(GlobalShortcutSpec.modifiers(cocoaFlags: NSEvent.ModifierFlags.command.rawValue),
                       GlobalShortcutSpec.command)
        XCTAssertEqual(GlobalShortcutSpec.modifiers(cocoaFlags: NSEvent.ModifierFlags.shift.rawValue),
                       GlobalShortcutSpec.shift)
        XCTAssertEqual(GlobalShortcutSpec.modifiers(cocoaFlags: NSEvent.ModifierFlags.option.rawValue),
                       GlobalShortcutSpec.option)
        XCTAssertEqual(GlobalShortcutSpec.modifiers(cocoaFlags: NSEvent.ModifierFlags.control.rawValue),
                       GlobalShortcutSpec.control)
    }

    func testCombinedModifiers() {
        let flags = NSEvent.ModifierFlags([.command, .shift]).rawValue
        XCTAssertEqual(GlobalShortcutSpec.modifiers(cocoaFlags: flags),
                       GlobalShortcutSpec.command | GlobalShortcutSpec.shift)

        let all = NSEvent.ModifierFlags([.command, .shift, .option, .control]).rawValue
        XCTAssertEqual(GlobalShortcutSpec.modifiers(cocoaFlags: all),
                       GlobalShortcutSpec.command | GlobalShortcutSpec.shift
                        | GlobalShortcutSpec.option | GlobalShortcutSpec.control)
    }

    func testUnrelatedFlagsAreIgnored() {
        let caps = NSEvent.ModifierFlags([.option, .capsLock]).rawValue
        XCTAssertEqual(GlobalShortcutSpec.modifiers(cocoaFlags: caps), GlobalShortcutSpec.option)

        let fn = NSEvent.ModifierFlags([.command, .function]).rawValue
        XCTAssertEqual(GlobalShortcutSpec.modifiers(cocoaFlags: fn), GlobalShortcutSpec.command)
    }

    func testNoModifiersYieldsZero() {
        XCTAssertEqual(GlobalShortcutSpec.modifiers(cocoaFlags: NSEvent.ModifierFlags([]).rawValue), 0)
        XCTAssertEqual(GlobalShortcutSpec.modifiers(cocoaFlags: 0), 0)
    }

    func testRejectsBareKeyWithoutCommandOptionOrControl() {
        let space = GlobalShortcutSpec(keyCode: 49, modifiers: 0)
        XCTAssertNotNil(space.validationMessage, "不带 ⌘/⌥/⌃ 的组合会抢走正常输入，必须拒绝")
    }

    func testRejectsSystemReservedCombinations() {
        XCTAssertNotNil(GlobalShortcutSpec(keyCode: 49, modifiers: GlobalShortcutSpec.command).validationMessage)
        XCTAssertNotNil(GlobalShortcutSpec(keyCode: 49, modifiers: GlobalShortcutSpec.control).validationMessage)
    }

    func testDefaultShortcutIsValid() {
        XCTAssertNil(GlobalShortcutSpec.default.validationMessage)
        XCTAssertEqual(GlobalShortcutSpec.default.modifiers, GlobalShortcutSpec.option)
    }

    func testDisplayNameIncludesModifierSymbols() {
        let name = GlobalShortcutSpec(keyCode: 49, modifiers: GlobalShortcutSpec.option).displayName
        XCTAssertTrue(name.contains("⌥"), "显示名要带上修饰键符号，实际：\(name)")
        XCTAssertTrue(name.contains("Space"), "显示名要带上按键名，实际：\(name)")
    }
}
