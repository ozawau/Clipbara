import SwiftUI
import AppKit

struct SelectableTextView: NSViewRepresentable {
    let text: String
    var isMonospaced: Bool = false
    var fontSize: CGFloat = 14
    var lineSpacing: CGFloat = 5
    var contentInsets: NSEdgeInsets = NSEdgeInsets(top: 18, left: 18, bottom: 18, right: 18)

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = MarginScrollView()
        scrollView.margin = contentInsets
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false
        scrollView.scrollerStyle = .overlay

        let contentSize = scrollView.contentSize
        let textContainer = NSTextContainer(
            size: NSSize(width: contentSize.width, height: .greatestFiniteMagnitude)
        )
        textContainer.widthTracksTextView = true
        textContainer.heightTracksTextView = false
        textContainer.lineFragmentPadding = 0

        let layoutManager = NSLayoutManager()
        layoutManager.addTextContainer(textContainer)

        let textStorage = NSTextStorage()
        textStorage.addLayoutManager(layoutManager)

        let textView = NSTextView(frame: .zero, textContainer: textContainer)
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.isRichText = false
        textView.allowsUndo = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainerInset = NSSize(width: 0, height: 0)
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.usesFindBar = false
        textView.usesFontPanel = false
        textView.smartInsertDeleteEnabled = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false

        scrollView.documentView = textView

        applyText(to: textView, colorScheme: context.environment.colorScheme)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView else { return }
        (scrollView as? MarginScrollView)?.margin = contentInsets
        applyText(to: textView, colorScheme: context.environment.colorScheme)
    }

    private func applyText(to textView: NSTextView, colorScheme: ColorScheme) {
        let font: NSFont = isMonospaced
            ? NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
            : NSFont.systemFont(ofSize: fontSize)

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = lineSpacing

        let textColor: NSColor = colorScheme == .dark
            ? NSColor(white: 0.92, alpha: 1.0)
            : NSColor(white: 0.18, alpha: 1.0)

        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: textColor,
            .paragraphStyle: paragraph
        ]

        let attributed = NSAttributedString(string: text, attributes: attributes)
        textView.textStorage?.setAttributedString(attributed)
    }
}

/// Keeps a fixed text margin across live resize.
///
/// A scroll view's `contentInsets` are rewritten while the window changes
/// size, so a margin stored there disappears. The text view's own container
/// inset is part of the text layout and stays put.
private final class MarginScrollView: NSScrollView {
    var margin: NSEdgeInsets = .init() {
        didSet { applyMargin() }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        automaticallyAdjustsContentInsets = false
        contentInsets = .init()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        automaticallyAdjustsContentInsets = false
        contentInsets = .init()
    }

    override func layout() {
        super.layout()
        if contentInsets.top != 0 || contentInsets.left != 0
            || contentInsets.bottom != 0 || contentInsets.right != 0 {
            contentInsets = NSEdgeInsets()
        }
        applyMargin()
    }

    private func applyMargin() {
        guard let textView = documentView as? NSTextView else { return }
        let inset = NSSize(
            width: max(margin.left, margin.right),
            height: max(margin.top, margin.bottom)
        )
        if textView.textContainerInset != inset {
            textView.textContainerInset = inset
        }
    }
}
