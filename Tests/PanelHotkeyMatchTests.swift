import CoreGraphics
import XCTest

final class PanelHotkeyMatchTests: XCTestCase {
    private let commandShift: CGEventFlags = [.maskCommand, .maskShift]

    func testCommandShiftVMatches() {
        XCTAssertTrue(PanelHotkeyMatch.matches(
            keyCode: 9,
            flags: commandShift,
            shortcutKeyCode: 9,
            shortcutFlags: commandShift
        ))
    }

    func testCapsLockDoesNotChangeTheMatch() {
        XCTAssertTrue(PanelHotkeyMatch.matches(
            keyCode: 9,
            flags: commandShift.union(.maskAlphaShift),
            shortcutKeyCode: 9,
            shortcutFlags: commandShift
        ))
    }

    func testCommandVAloneDoesNotMatch() {
        XCTAssertFalse(PanelHotkeyMatch.matches(
            keyCode: 9,
            flags: .maskCommand,
            shortcutKeyCode: 9,
            shortcutFlags: commandShift
        ))
    }

    func testControlShiftVDoesNotMatchCommandShiftV() {
        XCTAssertFalse(PanelHotkeyMatch.matches(
            keyCode: 9,
            flags: [.maskControl, .maskShift],
            shortcutKeyCode: 9,
            shortcutFlags: commandShift
        ))
    }

    func testMissingShortcutNeverMatches() {
        XCTAssertFalse(PanelHotkeyMatch.matches(
            keyCode: 9,
            flags: commandShift,
            shortcutKeyCode: nil,
            shortcutFlags: commandShift
        ))
    }
}
