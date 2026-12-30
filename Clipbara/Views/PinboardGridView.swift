import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct PinboardGridView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var modelContext

    let pinboardId: UUID

    @Query(sort: \Pinboard.displayOrder) private var allPinboards: [Pinboard]

    @State private var orderedEntries: [PinboardEntry] = []
    @State private var draggingEntry: PinboardEntry?

    private var pinboard: Pinboard? {
        allPinboards.first { $0.id == pinboardId }
    }

    /// Entries that match the current search and Type/Date filters, in pinboard order.
    private var visibleEntries: [PinboardEntry] {
        let items = orderedEntries.compactMap(\.clipboardItem)
        let allowedIDs = Set(appState.searchState.filteredItems(from: items).map(\.id))
        return orderedEntries.filter { entry in
            guard let id = entry.clipboardItem?.id else { return false }
            return allowedIDs.contains(id)
        }
    }

    private var visibleItems: [ClipboardItem] {
        visibleEntries.compactMap(\.clipboardItem)
    }

    /// Reordering a filtered subset would scramble hidden cards, so drag stays off while searching.
    private var allowsReorder: Bool {
        !appState.searchState.isActive
    }

    var body: some View {
        Group {
            if orderedEntries.isEmpty {
                PanelEmptyState(
                    title: "Empty Pinboard",
                    systemImage: "pin.slash",
                    message: "Drag clips here or use the card menu"
                )
            } else if visibleEntries.isEmpty {
                PanelEmptyState(
                    title: "No Results",
                    systemImage: "magnifyingglass",
                    message: "Try a different search or filter"
                )
            } else {
                GeometryReader { geo in
                    let cardH = min(
                        max(geo.size.height - DesignTokens.Grid.verticalPadding * 2, DesignTokens.Grid.minCardHeight),
                        DesignTokens.Grid.maxCardHeight
                    )
                    let cardW = min(
                        max(cardH * DesignTokens.Grid.cardAspect, DesignTokens.Grid.minCardWidth),
                        DesignTokens.Grid.maxCardWidth
                    )
                    let rows = [GridItem(.fixed(cardH), spacing: 10)]
                    let entries = visibleEntries

                    ScrollViewReader { proxy in
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHGrid(rows: rows, spacing: DesignTokens.Grid.cardSpacing) {
                                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                                    if let item = entry.clipboardItem {
                                        cardView(
                                            entry: entry,
                                            item: item,
                                            index: index,
                                            cardWidth: cardW,
                                            cardHeight: cardH
                                        )
                                        .id(entry.id)
                                    }
                                }
                            }
                            .padding(.horizontal, DesignTokens.Grid.horizontalPadding)
                            .padding(.vertical, DesignTokens.Grid.verticalPadding)
                        }
                        .onChange(of: appState.searchState.selectedIndex) { _, newIndex in
                            if let idx = newIndex, idx < entries.count {
                                withAnimation(.easeOut(duration: 0.15)) {
                                    proxy.scrollTo(entries[idx].id, anchor: .center)
                                }
                            }
                        }
                    }
                    .onAppear {
                        syncNavigationItems(visibleItems)
                    }
                    .onChange(of: visibleEntries.map(\.id)) { _, _ in
                        syncNavigationItems(visibleItems)
                    }
                }
            }
        }
        .onAppear { syncEntries() }
        // A drag that ended outside the grid (on a tab, or cancelled) never
        // reaches the reorder delegate, which would leave the card dimmed.
        .onChange(of: appState.draggedClipboardItemID) { _, id in
            if id == nil { draggingEntry = nil }
        }
        .onChange(of: pinboard?.entries.count) { _, _ in syncEntries() }
        .onChange(of: appState.panelPresentationID) { _, _ in
            if appState.selectedTab == .pinboard(pinboardId) {
                syncEntries()
            }
        }
        .onChange(of: appState.searchState.debouncedSearchText) { _, _ in
            syncVisibleNavigation()
        }
        .onChange(of: appState.searchState.selectedContentTypes) { _, _ in
            syncVisibleNavigation()
        }
        .onChange(of: appState.searchState.dateFilter) { _, _ in
            syncVisibleNavigation()
        }
    }

    @ViewBuilder
    private func cardView(entry: PinboardEntry, item: ClipboardItem, index: Int, cardWidth: CGFloat, cardHeight: CGFloat) -> some View {
        let isDragging = draggingEntry?.id == entry.id

        ClipboardCardView(
            item: item,
            isSelected: appState.searchState.isSelected(index),
            searchText: appState.searchState.debouncedSearchText,
            cardWidth: cardWidth,
            cardHeight: cardHeight,
            pinboards: allPinboards,
            enableDrag: false,
            showsManagementMenu: false,
            onSelect: { _, mods in
                if mods.contains(.command) {
                    appState.searchState.commandSelect(index)
                } else if mods.contains(.shift) {
                    appState.searchState.shiftSelect(index)
                } else {
                    appState.searchState.selectSingle(index)
                }
            },
            onPaste: { selected in
                appState.paste(selected)
            },
            onRemoveFromPinboard: {
                removeEntry(entry)
            },
            currentPinboardID: pinboardId,
            onMoveToPinboard: { destination in
                takeOut(entry) { appState.moveToPinboard(entry, destination: destination) }
            }
        )
        .opacity(isDragging ? 0.3 : 1.0)
        .scaleEffect(isDragging ? 0.95 : 1.0)
        .animation(.easeInOut(duration: 0.15), value: isDragging)
        .modifier(PinboardReorderModifier(
            isEnabled: allowsReorder,
            entry: entry,
            item: item,
            pinboardId: pinboardId,
            orderedEntries: $orderedEntries,
            draggingEntry: $draggingEntry,
            commitOrder: commitOrder
        ))
    }

    private func syncEntries() {
        let current = (pinboard?.entries ?? [])
            .filter { !$0.isDeleted && $0.clipboardItem != nil }
            .sorted { $0.displayOrder < $1.displayOrder }
        if orderedEntries.map(\.id) != current.map(\.id) {
            orderedEntries = current
        }
        syncVisibleNavigation()
        if !appState.searchState.isActive {
            appState.panelController.resizeToContentItemCount(current.count)
        }
    }

    private func syncVisibleNavigation() {
        guard appState.selectedTab == .pinboard(pinboardId) else { return }
        syncNavigationItems(visibleItems)
    }

    private func syncNavigationItems(_ items: [ClipboardItem]) {
        appState.currentFilteredItems = items
        appState.searchState.ensureSelection(itemCount: items.count)
    }

    private func commitOrder() {
        for (index, entry) in orderedEntries.enumerated() {
            entry.displayOrder = index
        }
    }

    private func removeEntry(_ entry: PinboardEntry) {
        takeOut(entry) { appState.removeFromPinboard(entry) }
    }

    /// Runs `change`, which takes `entry` out of this pinboard, and keeps the
    /// selection on the card that slides into its place.
    private func takeOut(_ entry: PinboardEntry, _ change: () -> Void) {
        let removedIndex = visibleEntries.firstIndex { $0.id == entry.id } ?? appState.searchState.selectedIndex ?? 0
        orderedEntries.removeAll { $0.id == entry.id }
        change()
        let remaining = visibleEntries
        syncNavigationItems(remaining.compactMap(\.clipboardItem))
        if !remaining.isEmpty {
            appState.searchState.selectSingle(min(removedIndex, remaining.count - 1))
        }
    }
}

/// Attaches pinboard reorder drag only when search and filters are idle.
private struct PinboardReorderModifier: ViewModifier {
    @Environment(AppState.self) private var appState

    let isEnabled: Bool
    let entry: PinboardEntry
    let item: ClipboardItem
    let pinboardId: UUID
    @Binding var orderedEntries: [PinboardEntry]
    @Binding var draggingEntry: PinboardEntry?
    let commitOrder: () -> Void

    func body(content: Content) -> some View {
        if isEnabled {
            content
                .onDrag {
                    draggingEntry = entry
                    // Dropping on another pinboard's tab moves the clip there.
                    appState.draggedClipboardItemID = item.id
                    appState.draggedPinboardEntry = .init(entryID: entry.id, clipID: item.id, pinboardID: pinboardId)
                    return item.dragProvider()
                }
                .onDrop(of: [.text], delegate: ReorderDropDelegate(
                    target: entry,
                    orderedEntries: $orderedEntries,
                    draggingEntry: $draggingEntry,
                    commitOrder: commitOrder
                ))
        } else {
            content
        }
    }
}

// MARK: - DropDelegate

private struct ReorderDropDelegate: DropDelegate {
    let target: PinboardEntry
    @Binding var orderedEntries: [PinboardEntry]
    @Binding var draggingEntry: PinboardEntry?
    let commitOrder: () -> Void

    func dropEntered(info: DropInfo) {
        guard let source = draggingEntry, source.id != target.id else { return }
        guard let sourceIndex = orderedEntries.firstIndex(where: { $0.id == source.id }),
              let destIndex = orderedEntries.firstIndex(where: { $0.id == target.id }) else { return }

        withAnimation(.easeInOut(duration: 0.2)) {
            orderedEntries.move(
                fromOffsets: IndexSet(integer: sourceIndex),
                toOffset: destIndex > sourceIndex ? destIndex + 1 : destIndex
            )
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        commitOrder()
        draggingEntry = nil
        return true
    }

    func dropExited(info: DropInfo) {
        // keep current order
    }

    func validateDrop(info: DropInfo) -> Bool {
        draggingEntry != nil
    }
}
