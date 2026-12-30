import SwiftUI
import SwiftData
import os
@preconcurrency import KeyboardShortcuts

struct PanelToast: Identifiable, Equatable {
    let id = UUID()
    let message: String
    let systemImage: String
}

@MainActor
@Observable
final class AppState {
    /// The one app-wide instance. Owned here rather than by SwiftUI state so it can
    /// never be recreated behind the hotkey and clipboard timer that point at it.
    static let shared = AppState()

    let clipboardMonitor = ClipboardMonitor()
    let pasteService = PasteService()
    let panelController = PanelController()
    let searchState = SearchState()
    let clipQueue = ClipQueue()
    let clipUndo = ClipUndoStack()

    var selectedTab: PanelTab = .history
    /// Published by NavigationBarView so shortcuts follow its exact display order.
    var orderedPinboardIDs: [UUID] = []
    var previewItem: ClipboardItem?
    var panelToast: PanelToast?
    var panelPresentationID = 0
    /// Bumped when a tab accent color changes so the nav bar refreshes.
    var tabColorRevision = 0
    var draggedClipboardItemID: UUID?
    /// Set while a card is dragged out of a pinboard, so dropping it on
    /// another pinboard's tab moves it there instead of copying it.
    struct DraggedPinboardEntry {
        let entryID: UUID
        let clipID: UUID
        let pinboardID: UUID
    }
    @ObservationIgnored var draggedPinboardEntry: DraggedPinboardEntry?
    /// The clip whose text is being edited in the preview (#54).
    var editingClipID: UUID?
    /// The card under the pointer. Space previews it instead of the selected
    /// card (#26).
    var hoveredClipID: UUID?
    /// True while ⌘ alone is held with the panel open: tabs show the number
    /// that ⌘-number jumps to (#53).
    var showsTabShortcutHints = false
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    private(set) var modelContainer: ModelContainer?

    /// Cached filtered items for keyboard navigation (updated by CardGridView)
    var currentFilteredItems: [ClipboardItem] = []

    @ObservationIgnored private var hasStarted = false
    /// Settings > General > Show Icon in Menu Bar. Missing means on (#25).
    nonisolated static let showsMenuBarIconDefaultsKey = "showMenuBarIcon"
    /// SwiftUI's `openSettings`, captured from the panel's content (built at
    /// launch) so AppKit paths can open Settings without the menu bar item:
    /// reopening the app and the panel's Settings item.
    @ObservationIgnored var openSettingsAction: (@MainActor () -> Void)?

    func start(modelContext: ModelContext, modelContainer: ModelContainer) {
        // App.init may run more than once; start the monitor and hotkeys only once.
        guard !hasStarted else { return }
        hasStarted = true
        RunningAppPolicy.applyOnLaunch()
        self.modelContainer = modelContainer
        clipQueue.attach(to: self)
        URLCommandHandler.shared.install(appState: self)
        clipboardMonitor.onCapture = { [weak self] item in
            self?.clipQueue.capture(item)
        }
        clipboardMonitor.start(modelContext: modelContext)
        ReviewPrompter.noteLaunch()
        panelController.onPanelWillHide = { [weak self] in
            self?.searchState.clearSession()
            self?.previewItem = nil
            ReviewPrompter.panelWillHide { [weak self] in
                self?.panelController.isVisible ?? false
            }
        }
        setupHotkey()

        // Render the panel once off screen so the first hotkey press is instant.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard let self, let container = self.modelContainer else { return }
            self.panelController.prewarm(modelContainer: container, appState: self)
        }
    }

    /// Drops a second toggle that arrives in the same moment. Carbon and the
    /// session-tap fallback can both see one ⌘⇧V; without this the shelf
    /// opens and closes again before it paints.
    @ObservationIgnored private var lastPanelToggle: ContinuousClock.Instant?

    func togglePanel() {
        let now = ContinuousClock.now
        if let lastPanelToggle, now - lastPanelToggle < .milliseconds(150) {
            Logger(subsystem: "com.minsang.PasteClip", category: "PanelHotkey")
                .info("toggle dropped as duplicate")
            return
        }
        Logger(subsystem: "com.minsang.PasteClip", category: "PanelHotkey")
            .info("toggle panel presented=\(self.panelController.isPresented, privacy: .public)")
        lastPanelToggle = now
        guard let container = modelContainer else { return }
        panelController.toggle(modelContainer: container, appState: self)
    }

    func toggleClipQueue() {
        clipQueue.toggle()
    }

    func markPanelPresented() {
        panelPresentationID += 1
    }

    func noteTabColorChanged() {
        tabColorRevision += 1
    }

    func selectForPreview(_ item: ClipboardItem?) {
        previewItem = item
    }

    func showToast(_ message: String, systemImage: String = "checkmark.circle.fill") {
        toastTask?.cancel()
        panelToast = PanelToast(message: message, systemImage: systemImage)
        toastTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1400))
            guard !Task.isCancelled else { return }
            panelToast = nil
        }
    }

    /// Shared paste path for panel and pinboard cards.
    /// - Parameter asPlainText: `nil` resolves from the setting combined with the Shift modifier.
    func paste(_ item: ClipboardItem, asPlainText: Bool? = nil) {
        // Picking a clip replaces the item the queue lined up, and the next
        // ⌘V would then drop the wrong one from the queue. End it instead.
        clipQueue.stop()
        let plain = asPlainText ?? PasteService.resolvePlainText()
        bumpClipToFront(item)
        clipboardMonitor.skipNextChange()
        pasteService.paste(item: item, asPlainText: plain)
        // Sync changeCount after the write so a mid-write poll cannot capture
        // stripped plain text as a new history card.
        clipboardMonitor.acknowledgeCurrentChange()
        finishPaste(
            restoreAfterPlain: plain && PasteService.shouldRestoreClipboardAfterPlainPaste(item)
                ? { self.pasteService.write(item: item, asPlainText: false) }
                : nil
        )
    }

    /// Pastes several cards as one plain-text block, joined with newlines (multi-select).
    func pasteJoined(_ items: [ClipboardItem]) {
        guard !items.isEmpty else { return }
        if items.count == 1 {
            paste(items[0])
            return
        }
        clipQueue.stop()
        let text = items.map(PasteService.joinableText(for:)).joined(separator: "\n")
        clipboardMonitor.skipNextChange()
        pasteService.paste(text: text)
        clipboardMonitor.acknowledgeCurrentChange()
        finishPaste(restoreAfterPlain: nil)
    }

    /// Hides the panel and, when Direct Paste is on, sends ⌘V to the previous app.
    private func finishPaste(restoreAfterPlain: (() -> Void)?) {
        if DirectPaste.isReady {
            let target = panelController.pasteTargetApp
            hidePanel(then: {
                Task { @MainActor in
                    // Let focus leave the panel and settle on the previous app
                    // before synthesizing ⌘V (especially after ⇧Return).
                    try? await Task.sleep(for: .milliseconds(60))
                    _ = DirectPaste.sendPasteShortcut(to: target)
                    // One-shot plain paste: put the original clip back so the
                    // card and clipboard keep their formatting for next time.
                    if let restoreAfterPlain {
                        try? await Task.sleep(for: .milliseconds(400))
                        self.clipboardMonitor.skipNextChange()
                        restoreAfterPlain()
                        self.clipboardMonitor.acknowledgeCurrentChange()
                    }
                }
            })
        } else {
            hidePanel()
        }
    }

    /// History is sorted by `copiedAt` newest-first; reusing a clip moves it to the front.
    func bumpClipToFront(_ item: ClipboardItem) {
        item.copiedAt = Date()
        try? modelContainer?.mainContext.save()
    }

    // MARK: - Deleting with undo (#45)

    func deleteClip(_ item: ClipboardItem, announce: Bool = true) {
        guard let context = modelContainer?.mainContext else { return }
        if hoveredClipID == item.id { hoveredClipID = nil }
        clipUndo.deleteClip(item, in: context)
        if announce {
            showToast(String(localized: "Deleted. Press \u{2318}Z to undo."), systemImage: "trash")
        }
    }

    /// Deletes several history clips; each deletion is its own undo step.
    func deleteClips(_ items: [ClipboardItem]) {
        guard !items.isEmpty else { return }
        if items.count == 1 {
            deleteClip(items[0])
            return
        }
        for item in items {
            deleteClip(item, announce: false)
        }
        showToast(
            String(localized: "Deleted \(items.count) clips. Press \u{2318}Z to undo."),
            systemImage: "trash"
        )
    }

    func removeFromPinboard(_ entry: PinboardEntry, announce: Bool = true) {
        guard let context = modelContainer?.mainContext else { return }
        clipUndo.removeEntry(entry, in: context)
        if announce {
            showToast(String(localized: "Removed from pinboard. Press \u{2318}Z to undo."), systemImage: "pin.slash")
        }
    }

    /// Removes several entries from a pinboard; each removal is its own undo step.
    func removeFromPinboard(_ entries: [PinboardEntry]) {
        guard !entries.isEmpty else { return }
        if entries.count == 1 {
            removeFromPinboard(entries[0])
            return
        }
        for entry in entries {
            removeFromPinboard(entry, announce: false)
        }
        showToast(
            String(localized: "Removed \(entries.count) from pinboard. Press \u{2318}Z to undo."),
            systemImage: "pin.slash"
        )
    }

    // MARK: - Editing (#54)

    /// Only plain text for now: editing rich text or HTML as text would drop
    /// its formatting.
    nonisolated static func canEdit(_ item: ClipboardItem) -> Bool {
        item.contentType == .plainText
    }

    func editClip(_ item: ClipboardItem) {
        panelController.beginEditing(item)
    }

    /// Opens the full-content window for a card (the same viewer as Quick Look).
    func showFullContent(_ item: ClipboardItem) {
        panelController.showFullContent(item)
    }

    func saveEdit(_ item: ClipboardItem, text: String) {
        editingClipID = nil
        guard let context = modelContainer?.mainContext, text != item.textContent else { return }
        clipUndo.editText(of: item, to: text, in: context)
        showToast(String(localized: "Saved. Press \u{2318}Z to undo."), systemImage: "pencil")
    }

    func cancelEdit() {
        editingClipID = nil
    }

    func moveToPinboard(_ entry: PinboardEntry, destination: Pinboard) {
        guard let context = modelContainer?.mainContext else { return }
        clipUndo.moveEntry(entry, to: destination, in: context)
        showToast(String(localized: "Moved to \(destination.name). Press \u{2318}Z to undo."), systemImage: "arrow.right.circle")
    }

    /// Handles a clip dropped on a pinboard tab. Returns false when the drag
    /// did not come from a pinboard, so the caller adds the clip instead.
    func dropDraggedPinboardEntry(clipID: UUID, on pinboardID: UUID) -> Bool {
        guard let drag = draggedPinboardEntry, drag.clipID == clipID else { return false }
        draggedPinboardEntry = nil
        guard drag.pinboardID != pinboardID, let context = modelContainer?.mainContext else { return true }
        let entryID = drag.entryID
        var entries = FetchDescriptor<PinboardEntry>(predicate: #Predicate { $0.id == entryID })
        entries.fetchLimit = 1
        var boards = FetchDescriptor<Pinboard>(predicate: #Predicate { $0.id == pinboardID })
        boards.fetchLimit = 1
        if let entry = try? context.fetch(entries).first, let board = try? context.fetch(boards).first {
            moveToPinboard(entry, destination: board)
        }
        return true
    }

    /// Returns false when there was nothing to restore.
    @discardableResult
    func undoDeletion() -> Bool {
        guard let context = modelContainer?.mainContext, clipUndo.undo(in: context) else { return false }
        showToast(String(localized: "Restored"), systemImage: "arrow.uturn.backward")
        return true
    }

    func hidePanel(then completion: (@MainActor @Sendable () -> Void)? = nil) {
        previewItem = nil
        hoveredClipID = nil
        draggedPinboardEntry = nil
        editingClipID = nil
        panelToast = nil
        toastTask?.cancel()
        draggedClipboardItemID = nil
        searchState.clearSession()
        selectedTab = .history
        panelController.hidePanel(then: completion)
    }

    /// Opens Settings in front, closing the panel first if it is open.
    func openSettings() {
        let open: @MainActor @Sendable () -> Void = { [weak self] in
            self?.openSettingsAction?()
            SettingsWindowFront.bring()
        }
        if panelController.isPresented {
            hidePanel(then: open)
        } else {
            open()
        }
    }

    func finishClipboardDrag() {
        draggedClipboardItemID = nil
        searchState.ensureSelection(itemCount: currentFilteredItems.count)
        panelController.restoreKeyboardNavigationFocus(activateApp: true)

        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(80))
            panelController.restoreKeyboardNavigationFocus(activateApp: true)
        }
    }

    var clearHistoryRequested = false

    private func setupHotkey() {
        KeyboardShortcuts.onKeyDown(for: .toggleHistoryPanel) { [weak self] in
            Task { @MainActor in
                let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "?"
                Logger(subsystem: "com.minsang.PasteClip", category: "PanelHotkey")
                    .info("carbon matched cmd-shift-v front=\(front, privacy: .public)")
                self?.togglePanel()
            }
        }
        KeyboardShortcuts.onKeyDown(for: .toggleClipQueue) { [weak self] in
            Task { @MainActor in
                self?.toggleClipQueue()
            }
        }
        KeyboardShortcuts.onKeyDown(for: .clearHistory) { [weak self] in
            Task { @MainActor in
                guard self?.panelController.isPresented == true else { return }
                self?.clearHistoryRequested = true
            }
        }

        // Carbon hotkeys can silently stop after sleep / some menu tracking.
        // Bouncing `isEnabled` reinstalls the event handler and soft-registers again.
        let refresh: (Notification) -> Void = { _ in
            Task { @MainActor in
                Self.refreshKeyboardShortcuts()
            }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main,
            using: refresh
        )
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main,
            using: refresh
        )
        // Screens waking (lid open, display reconnect) without a full system wake.
        // Also drop a panel stranded on an unplugged display — setFrame alone
        // will not bring it back, which made ⌘⇧V look dead after unplugging.
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                Self.refreshKeyboardShortcuts()
                guard let self else { return }
                self.panelController.handleScreensChanged(
                    modelContainer: self.modelContainer,
                    appState: self
                )
            }
        }

        // Cursor keeps ⌘⇧V for itself while it is focused, so the Carbon
        // hotkey never arrives. The tap sees the key first. App Store builds
        // cannot use an event tap (Accessibility, guideline 2.4.5).
        #if !APPSTORE
        PanelHotkeyFallback.shared.install()
        #endif
    }

    /// Re-bind Carbon hotkeys without dropping our `onKeyDown` handlers.
    private static func refreshKeyboardShortcuts() {
        KeyboardShortcuts.isEnabled = false
        KeyboardShortcuts.isEnabled = true
    }
}
