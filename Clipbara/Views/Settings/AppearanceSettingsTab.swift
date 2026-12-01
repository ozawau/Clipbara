import SwiftUI
import AppKit

enum AppTheme: String, CaseIterable {
    case system = "System"
    case light = "Light"
    case dark = "Dark"

    /// Localized label. `rawValue` is what is stored in UserDefaults.
    var displayName: String {
        switch self {
        case .system: String(localized: "System")
        case .light: String(localized: "Light")
        case .dark: String(localized: "Dark")
        }
    }
}

struct AppearanceSettingsTab: View {
    @AppStorage("appTheme") private var appTheme: String = AppTheme.system.rawValue
    @AppStorage(PanelController.animatesPanelDefaultsKey) private var animatesPanel: Bool = true
    @AppStorage(PanelAppearance.backgroundColorHexKey) private var backgroundColorHex = PanelAppearance.defaultColorHex
    @AppStorage(PanelAppearance.backgroundOpacityKey) private var backgroundOpacity = PanelAppearance.defaultOpacity
    @AppStorage(PanelAppearance.cardFontNameKey) private var cardFontName = ""
    @AppStorage(PanelAppearance.cardFontSizeKey) private var cardFontSize = PanelAppearance.defaultFontSize
    @State private var reducesMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    @State private var fontFamilies: [String] = []

    var body: some View {
        Form {
            Picker("Theme", selection: $appTheme) {
                ForEach(AppTheme.allCases, id: \.rawValue) { theme in
                    Text(theme.displayName).tag(theme.rawValue)
                }
            }
            .pickerStyle(.menu)
            .onChange(of: appTheme) { _, newValue in
                applyTheme(newValue)
            }

            Section("Panel Background") {
                // AppKit controls, not SwiftUI's ColorPicker and Slider: those
                // write their initial value back into the binding on appear
                // and wipe a saved color.
                HStack {
                    Text("Background Color")
                    Spacer()
                    PanelColorWell(hex: $backgroundColorHex)
                        .frame(width: 44, height: 24)
                }

                HStack {
                    Text("Background Opacity")
                    PanelValueSlider(value: $backgroundOpacity, min: 0, max: 1)
                    Text(verbatim: "\(Int((backgroundOpacity * 100).rounded()))%")
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 40, alignment: .trailing)
                }

                Text("0% leaves the frosted glass untouched. Higher values mix this color over it.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section("Card Text") {
                Picker("Card Font", selection: $cardFontName) {
                    Text("System Font").tag("")
                    Divider()
                    ForEach(fontChoices, id: \.self) { family in
                        Text(verbatim: family).tag(family)
                    }
                }
                .pickerStyle(.menu)

                HStack {
                    Text("Font Size")
                    PanelValueSlider(
                        value: $cardFontSize,
                        min: PanelAppearance.minFontSize,
                        max: PanelAppearance.maxFontSize,
                        step: 1
                    )
                    Text(verbatim: "\(Int(cardFontSize.rounded()))")
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 28, alignment: .trailing)
                }

                Text(verbatim: "Aa Clipboard 剪贴板")
                    .cardBodyFont()
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
            }

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Animate Panel")
                    Group {
                        if reducesMotion {
                            Text("Off while Reduce Motion is on in System Settings > Accessibility > Display.")
                        } else {
                            Text("Slide the history panel in and out. When off, it appears and closes at once.")
                        }
                    }
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Toggle("", isOn: $animatesPanel)
                    .labelsHidden()
                    .disabled(reducesMotion)
            }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(
                for: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification
            )) { _ in
                reducesMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            }
        }
        .formStyle(.grouped)
        .padding()
        .onAppear {
            applyTheme(appTheme)
            if fontFamilies.isEmpty {
                fontFamilies = NSFontManager.shared.availableFontFamilies.sorted {
                    $0.localizedStandardCompare($1) == .orderedAscending
                }
            }
        }
    }

    /// The saved family stays selectable even if it is missing from the current list.
    private var fontChoices: [String] {
        guard !cardFontName.isEmpty, !fontFamilies.contains(cardFontName) else { return fontFamilies }
        return [cardFontName] + fontFamilies
    }

    private func applyTheme(_ theme: String) {
        switch AppTheme(rawValue: theme) {
        case .light:
            NSApp.appearance = NSAppearance(named: .aqua)
        case .dark:
            NSApp.appearance = NSAppearance(named: .darkAqua)
        default:
            NSApp.appearance = nil
        }
    }
}

/// Color well that reports a change only when the user picks a color.
private struct PanelColorWell: NSViewRepresentable {
    @Binding var hex: String

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSColorWell {
        let well = NSColorWell()
        well.color = NSColor(hexRGB: hex) ?? .systemGray
        well.target = context.coordinator
        well.action = #selector(Coordinator.changed(_:))
        return well
    }

    func updateNSView(_ well: NSColorWell, context: Context) {
        context.coordinator.parent = self
        let next = NSColor(hexRGB: hex) ?? .systemGray
        if well.color.hexRGB != next.hexRGB {
            well.color = next
        }
    }

    final class Coordinator: NSObject {
        var parent: PanelColorWell
        init(_ parent: PanelColorWell) { self.parent = parent }

        @objc func changed(_ sender: NSColorWell) {
            guard let hex = sender.color.hexRGB, hex != parent.hex else { return }
            parent.hex = hex
        }
    }
}

/// Slider that reports a change only while the user is dragging.
private struct PanelValueSlider: NSViewRepresentable {
    @Binding var value: Double
    var min: Double
    var max: Double
    var step: Double? = nil

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSSlider {
        let slider = NSSlider(
            value: value,
            minValue: min,
            maxValue: max,
            target: context.coordinator,
            action: #selector(Coordinator.changed(_:))
        )
        slider.isContinuous = true
        return slider
    }

    func updateNSView(_ slider: NSSlider, context: Context) {
        context.coordinator.parent = self
        if abs(slider.minValue - min) > 0.0001 { slider.minValue = min }
        if abs(slider.maxValue - max) > 0.0001 { slider.maxValue = max }
        if abs(slider.doubleValue - value) > 0.0001 {
            slider.doubleValue = value
        }
    }

    final class Coordinator: NSObject {
        var parent: PanelValueSlider
        init(_ parent: PanelValueSlider) { self.parent = parent }

        @objc func changed(_ sender: NSSlider) {
            var next = sender.doubleValue
            if let step = parent.step, step > 0 {
                next = (next / step).rounded() * step
            }
            parent.value = next
        }
    }
}

private extension NSColor {
    var hexRGB: String? {
        guard let rgb = usingColorSpace(.sRGB) else { return nil }
        let r = Int((rgb.redComponent * 255).rounded())
        let g = Int((rgb.greenComponent * 255).rounded())
        let b = Int((rgb.blueComponent * 255).rounded())
        return String(format: "%02X%02X%02X", r, g, b)
    }

    convenience init?(hexRGB: String) {
        var hex = hexRGB.trimmingCharacters(in: .whitespacesAndNewlines)
        hex = hex.replacingOccurrences(of: "#", with: "")
        guard hex.count == 6, let number = UInt64(hex, radix: 16) else { return nil }
        self.init(
            srgbRed: CGFloat((number & 0xFF0000) >> 16) / 255,
            green: CGFloat((number & 0x00FF00) >> 8) / 255,
            blue: CGFloat(number & 0x0000FF) / 255,
            alpha: 1
        )
    }
}
