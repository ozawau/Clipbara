import AppKit
import SwiftUI

/// One resizable window for “View Full Content”.
///
/// It stays open after the history panel closes. Pinning raises it above
/// other apps’ windows; unpinning lets those windows cover it again.
@MainActor
final class FullContentWindowController: NSObject, NSWindowDelegate {
    static let shared = FullContentWindowController()

    static let pinDefaultsKey = "fullContentWindowPinned"
    static let fontSizeDefaultsKey = "fullContentFontSize"
    private static let frameAutosaveName = "ClipbaraFullContent"

    private var window: NSWindow?
    private var model: FullContentModel?
    /// While the history shelf is up it is a floating panel, so this window
    /// has to float too or the shelf hides it. Unpin only drops to a normal
    /// window once the shelf is gone, which is when other apps can cover it.
    private var historyPanelVisible = false

    func show(item: ClipboardItem, appState: AppState, historyPanelVisible: Bool) {
        self.historyPanelVisible = historyPanelVisible
        if let model {
            model.item = item
            model.appState = appState
        } else {
            model = FullContentModel(item: item, appState: appState)
        }
        guard let model else { return }

        let window = ensureWindow(model: model)
        window.title = item.userTitle ?? item.contentType.displayName
        updateLevel()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func noteHistoryPanelVisible(_ visible: Bool) {
        historyPanelVisible = visible
        updateLevel()
    }

    /// The shelf has left the screen. Drop to a normal window unless pinned,
    /// and keep this window in front — it was just opened from that shelf.
    func revealAfterPanelHidden() {
        historyPanelVisible = false
        updateLevel()
        guard let window, window.isVisible else { return }
        window.makeKeyAndOrderFront(nil)
    }

    func setPinned(_ pinned: Bool) {
        updateLevel()
        if pinned {
            window?.orderFrontRegardless()
        }
    }

    private func ensureWindow(model: FullContentModel) -> NSWindow {
        if let window { return window }

        let hosting = NSHostingController(rootView: FullContentView(model: model))
        let window = NSWindow(contentViewController: hosting)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = false
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 420, height: 280)
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.delegate = self
        window.setFrameAutosaveName(Self.frameAutosaveName)
        if window.frame.width < 420 || window.frame.height < 280 {
            window.setContentSize(NSSize(width: 720, height: 520))
            window.center()
        }
        self.window = window
        return window
    }

    private func updateLevel() {
        guard let window else { return }
        let pinned = model?.pinned ?? false
        window.level = (pinned || historyPanelVisible) ? .floating : .normal
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
    }
}

@MainActor
@Observable
final class FullContentModel {
    var item: ClipboardItem
    var appState: AppState
    var pinned: Bool
    var fontSize: Double

    static let minFontSize = 11.0
    static let maxFontSize = 28.0

    init(item: ClipboardItem, appState: AppState) {
        self.item = item
        self.appState = appState
        let defaults = UserDefaults.standard
        pinned = defaults.bool(forKey: FullContentWindowController.pinDefaultsKey)
        let stored = defaults.object(forKey: FullContentWindowController.fontSizeDefaultsKey) as? NSNumber
        let size = stored?.doubleValue ?? 15
        fontSize = min(Self.maxFontSize, max(Self.minFontSize, size))
    }

    var showsFontControls: Bool { item.contentType != .image }

    var canDecreaseFont: Bool { fontSize > Self.minFontSize + 0.1 }
    var canIncreaseFont: Bool { fontSize < Self.maxFontSize - 0.1 }

    func decreaseFont() {
        setFontSize(fontSize - 1)
    }

    func increaseFont() {
        setFontSize(fontSize + 1)
    }

    func setPinned(_ pinned: Bool) {
        self.pinned = pinned
        UserDefaults.standard.set(pinned, forKey: FullContentWindowController.pinDefaultsKey)
        FullContentWindowController.shared.setPinned(pinned)
    }

    private func setFontSize(_ size: Double) {
        let next = min(Self.maxFontSize, max(Self.minFontSize, size.rounded()))
        guard next != fontSize else { return }
        fontSize = next
        UserDefaults.standard.set(next, forKey: FullContentWindowController.fontSizeDefaultsKey)
    }
}

private struct FullContentView: View {
    @Bindable var model: FullContentModel

    var body: some View {
        VStack(spacing: 0) {
            controlBar
            Divider()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onExitCommand {
            NSApp.keyWindow?.close()
        }
    }

    private var controlBar: some View {
        HStack(spacing: 8) {
            if model.showsFontControls {
                fontControls
            }
            Spacer(minLength: 8)
            Button {
                model.setPinned(!model.pinned)
            } label: {
                Image(systemName: model.pinned ? "pin.fill" : "pin")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 28, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(model.pinned ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            .help(model.pinned ? String(localized: "Unpin") : String(localized: "Pin to Front"))

            Button {
                model.appState.paste(model.item)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "doc.on.clipboard")
                        .font(.system(size: 11, weight: .medium))
                    Text("Paste")
                        .font(.system(size: 12, weight: .semibold))
                }
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(Color.accentColor.opacity(0.13))
                .foregroundStyle(Color.accentColor)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var fontControls: some View {
        HStack(spacing: 2) {
            fontButton(
                systemImage: "textformat.size.smaller",
                help: String(localized: "Decrease Font Size"),
                enabled: model.canDecreaseFont,
                action: model.decreaseFont
            )
            Text(verbatim: "\(Int(model.fontSize.rounded()))")
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 24)
            fontButton(
                systemImage: "textformat.size.larger",
                help: String(localized: "Increase Font Size"),
                enabled: model.canIncreaseFont,
                action: model.increaseFont
            )
        }
        .padding(.horizontal, 4)
        .background(Color.primary.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    private func fontButton(
        systemImage: String,
        help: String,
        enabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .medium))
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .opacity(enabled ? 1 : 0.35)
        .disabled(!enabled)
        .help(help)
    }

    @ViewBuilder
    private var content: some View {
        switch model.item.contentType {
        case .image:
            imageContent
        case .url:
            labeledContent(
                systemImage: "globe",
                tint: .teal,
                title: urlDomain,
                body: model.item.textContent ?? ""
            )
        case .fileURL:
            labeledContent(
                systemImage: "doc",
                tint: .orange,
                title: fileName,
                body: model.item.textContent ?? ""
            )
        case .color:
            colorContent
        case .plainText, .richText, .html, .unknown:
            SelectableTextView(
                text: model.item.textContent ?? "",
                isMonospaced: isCode,
                fontSize: model.fontSize,
                lineSpacing: 5
            )
        }
    }

    private var imageContent: some View {
        Group {
            if let image = NSImage(data: model.item.rawData), image.size.width > 0 {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .padding(16)
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "photo")
                        .font(.system(size: 28))
                        .foregroundStyle(.tertiary)
                    Text("Unable to load image")
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func labeledContent(systemImage: String, tint: Color, title: String, body: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .font(.system(size: max(14, model.fontSize), weight: .semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.system(size: model.fontSize + 2, weight: .semibold))
                    .lineLimit(2)
                    .textSelection(.enabled)
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 8)

            SelectableTextView(
                text: body,
                isMonospaced: model.item.contentType == .url,
                fontSize: model.fontSize,
                lineSpacing: 4,
                contentInsets: NSEdgeInsets(top: 4, left: 16, bottom: 16, right: 16)
            )
        }
    }

    private var colorContent: some View {
        let hex = model.item.textContent ?? ""
        return VStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(hex: hex) ?? .gray)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                )
                .padding(.horizontal, 16)
                .padding(.top, 16)
            Text(hex.isEmpty ? String(localized: "Color") : hex)
                .font(.system(size: model.fontSize, weight: .semibold, design: .monospaced))
                .textSelection(.enabled)
                .padding(.bottom, 16)
        }
    }

    private var urlDomain: String {
        let raw = model.item.textContent ?? ""
        return URL(string: raw)?.host ?? raw
    }

    private var fileName: String {
        model.item.textContent?.components(separatedBy: "/").last ?? String(localized: "File")
    }

    private var isCode: Bool {
        let sample = model.item.textContent?.prefix(2000) ?? ""
        let markers = ["func ", "var ", "let ", "class ", "struct ", "import ", "def ", "return ", "{", "}", "=>", "->"]
        return markers.contains { sample.contains($0) }
    }
}
