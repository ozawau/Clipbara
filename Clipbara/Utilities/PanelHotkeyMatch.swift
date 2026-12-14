import AppKit
import CoreGraphics

/// Whether a key-down is the history-panel shortcut.
///
/// Carbon hotkeys are not delivered while some focused apps (Cursor) claim
/// the same combo. A session event tap still sees the key; this is the check
/// it shares with unit tests.
enum PanelHotkeyMatch {
    static let relevantFlags: CGEventFlags = [.maskCommand, .maskShift, .maskAlternate, .maskControl]

    static func matches(
        keyCode: Int64,
        flags: CGEventFlags,
        shortcutKeyCode: Int64?,
        shortcutFlags: CGEventFlags
    ) -> Bool {
        guard let shortcutKeyCode, keyCode == shortcutKeyCode else { return false }
        return flags.intersection(relevantFlags) == shortcutFlags
    }

    static func eventFlags(from modifiers: NSEvent.ModifierFlags) -> CGEventFlags {
        var flags: CGEventFlags = []
        if modifiers.contains(.command) { flags.insert(.maskCommand) }
        if modifiers.contains(.shift) { flags.insert(.maskShift) }
        if modifiers.contains(.option) { flags.insert(.maskAlternate) }
        if modifiers.contains(.control) { flags.insert(.maskControl) }
        return flags
    }
}
