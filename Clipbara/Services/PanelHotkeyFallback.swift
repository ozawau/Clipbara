import AppKit
import CoreGraphics
import KeyboardShortcuts
import os

/// Opens the history panel when the focused app eats the Carbon hotkey.
///
/// `RegisterEventHotKey` never fires while Cursor is focused: the key is
/// delivered to that app instead. A session tap sits in front of the app, so
/// ⌘⇧V still toggles the shelf. Other apps never see this path, because the
/// Carbon hotkey consumes the event before the tap.
final class PanelHotkeyFallback: @unchecked Sendable {
    static let shared = PanelHotkeyFallback()
    private static let logger = Logger(subsystem: "com.minsang.PasteClip", category: "PanelHotkey")

    private let lock = NSLock()
    private var keyCode: Int64?
    private var flags: CGEventFlags = []
    private var port: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    private init() {}

    func install() {
        let center = NotificationCenter.default
        center.addObserver(
            forName: Notification.Name("KeyboardShortcuts_shortcutByNameDidChange"),
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                PanelHotkeyFallback.shared.applyCurrentShortcut()
            }
        }
        applyCurrentShortcut()
        startTapIfNeeded()
    }

    private func applyCurrentShortcut() {
        let shortcut = KeyboardShortcuts.getShortcut(for: .toggleHistoryPanel)
        lock.lock()
        keyCode = shortcut.map { Int64($0.carbonKeyCode) }
        flags = PanelHotkeyMatch.eventFlags(from: shortcut?.modifiers ?? [])
        lock.unlock()
    }

    private func startTapIfNeeded() {
        guard port == nil else { return }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: Self.handle,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            PanelHotkeyFallback.logger.error("session tap failed to start")
            return
        }
        PanelHotkeyFallback.logger.info("session tap started")
        lock.lock()
        self.port = port
        lock.unlock()
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
    }

    private static let handle: CGEventTapCallBack = { _, type, event, userInfo in
        guard let userInfo else { return Unmanaged.passUnretained(event) }
        let fallback = Unmanaged<PanelHotkeyFallback>.fromOpaque(userInfo).takeUnretainedValue()
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            fallback.reenable()
            return Unmanaged.passUnretained(event)
        }
        guard type == .keyDown, fallback.matches(event) else {
            return Unmanaged.passUnretained(event)
        }
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "?"
        PanelHotkeyFallback.logger.info("tap matched cmd-shift-v front=\(front, privacy: .public)")
        Task { @MainActor in
            AppState.shared.togglePanel()
        }
        return nil
    }

    private func matches(_ event: CGEvent) -> Bool {
        if event.getIntegerValueField(.keyboardEventAutorepeat) != 0 {
            return false
        }
        lock.lock()
        let shortcutKeyCode = keyCode
        let shortcutFlags = flags
        lock.unlock()
        return PanelHotkeyMatch.matches(
            keyCode: event.getIntegerValueField(.keyboardEventKeycode),
            flags: event.flags,
            shortcutKeyCode: shortcutKeyCode,
            shortcutFlags: shortcutFlags
        )
    }

    private func reenable() {
        lock.lock()
        let port = self.port
        lock.unlock()
        if let port {
            CGEvent.tapEnable(tap: port, enable: true)
        }
    }
}
