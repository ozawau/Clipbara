import SwiftUI
import AppKit

/// Hosts SwiftUI without the opaque backing `NSHostingView` paints, so the
/// panel chrome behind it (frosted glass) stays visible.
class ClearHostingView<Content: View>: NSHostingView<Content> {
    override var isOpaque: Bool { false }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        clearBacking()
    }

    override func layout() {
        super.layout()
        clearBacking()
    }

    override func updateLayer() {
        super.updateLayer()
        clearBacking()
    }

    private func clearBacking() {
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.isOpaque = false
    }
}

/// System frosted-glass chrome. macOS 26 uses Liquid Glass; earlier systems
/// use the popover vibrancy material, which is the same blur the system uses
/// for floating panels.
enum PanelGlass {
    static func embed(content: NSView, frame: NSRect, cornerRadius: CGFloat) -> NSView {
        content.frame = NSRect(origin: .zero, size: frame.size)
        content.autoresizingMask = [.width, .height]

        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView(frame: frame)
            glass.style = .regular
            glass.cornerRadius = cornerRadius
            glass.contentView = content
            return glass
        }

        let effect = NSVisualEffectView(frame: frame)
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.isEmphasized = true
        if cornerRadius > 0 {
            effect.wantsLayer = true
            effect.layer?.cornerRadius = cornerRadius
            effect.layer?.masksToBounds = true
        }
        effect.addSubview(content)
        return effect
    }
}
