import AppKit
import Foundation
import SwiftUI

/// Persists History / pinboard tab accent colors without touching the SwiftData schema.
@MainActor
enum TabColorStore {
    private static let historyHexKey = "historyTabColorHex"
    private static let pinboardHexKey = "pinboardTabColorHexes"
    /// Legacy index-based keys; read once for migration.
    private static let legacyHistoryIndexKey = "historyTabColorIndex"
    private static let legacyPinboardIndexKey = "pinboardTabColorIndices"

    /// Quick-pick swatches (Custom opens the system color panel for any color).
    static let presetColors: [Color] = [
        Color(red: 0.94, green: 0.30, blue: 0.29), // red
        Color(red: 0.97, green: 0.58, blue: 0.16), // orange
        Color(red: 0.96, green: 0.77, blue: 0.10), // yellow
        Color(red: 0.25, green: 0.73, blue: 0.40), // green
        Color(red: 0.13, green: 0.68, blue: 0.75), // teal
        Color(red: 0.23, green: 0.44, blue: 0.95), // blue
        Color(red: 0.45, green: 0.36, blue: 0.90), // indigo
        Color(red: 0.72, green: 0.36, blue: 0.86), // purple
        Color(red: 0.93, green: 0.36, blue: 0.62), // pink
    ]

    /// Back-compat alias used by older call sites / default assignment.
    static var colors: [Color] { presetColors }

    static func color(at index: Int) -> Color {
        let count = presetColors.count
        let normalized = ((index % count) + count) % count
        return presetColors[normalized]
    }

    static func historyColor() -> Color {
        color(fromHex: historyHex())
    }

    static func historyHex() -> String {
        if let hex = UserDefaults.standard.string(forKey: historyHexKey), isValidHex(hex) {
            return normalizedHex(hex)
        }
        // Migrate legacy index storage.
        let index = UserDefaults.standard.integer(forKey: legacyHistoryIndexKey)
        let hex = hex(from: color(at: index))
        UserDefaults.standard.set(hex, forKey: historyHexKey)
        return hex
    }

    static func setHistoryColor(_ color: Color) {
        setHistoryColor(hex: hex(from: color))
    }

    static func setHistoryColor(hex: String) {
        UserDefaults.standard.set(normalizedHex(hex), forKey: historyHexKey)
    }

    static func setHistoryColor(index: Int) {
        setHistoryColor(color(at: index))
    }

    static func color(for pinboardID: UUID) -> Color {
        color(fromHex: hex(for: pinboardID))
    }

    static func hex(for pinboardID: UUID) -> String {
        let map = pinboardHexMap()
        if let stored = map[pinboardID.uuidString], isValidHex(stored) {
            return normalizedHex(stored)
        }
        // Migrate legacy index map, or fall back to a stable hash.
        if let legacy = legacyPinboardIndexMap()[pinboardID.uuidString] {
            let hex = hex(from: color(at: legacy))
            var updated = map
            updated[pinboardID.uuidString] = hex
            UserDefaults.standard.set(updated, forKey: pinboardHexKey)
            return hex
        }
        var hasher = Hasher()
        hasher.combine(pinboardID)
        let hashed = hasher.finalize()
        return hex(from: color(at: Int(UInt(bitPattern: hashed) % UInt(presetColors.count))))
    }

    static func setColor(_ color: Color, for pinboardID: UUID) {
        setColor(hex: hex(from: color), for: pinboardID)
    }

    static func setColor(hex: String, for pinboardID: UUID) {
        var map = pinboardHexMap()
        map[pinboardID.uuidString] = normalizedHex(hex)
        UserDefaults.standard.set(map, forKey: pinboardHexKey)
    }

    static func setColor(index: Int, for pinboardID: UUID) {
        setColor(color(at: index), for: pinboardID)
    }

    /// Assigns the least-used preset when a pinboard is created.
    static func assignDefaultColor(for pinboardID: UUID, existingIDs: [UUID]) {
        var map = pinboardHexMap()
        guard map[pinboardID.uuidString] == nil else { return }
        let used = Set(existingIDs.map { hex(for: $0) })
        let presets = presetColors.map { hex(from: $0) }
        let preferred = presets.first { !used.contains($0) }
            ?? presets[existingIDs.count % presets.count]
        map[pinboardID.uuidString] = preferred
        UserDefaults.standard.set(map, forKey: pinboardHexKey)
    }

    static func hex(from color: Color) -> String {
        let nsColor = NSColor(color)
        guard let rgb = nsColor.usingColorSpace(.sRGB) else { return "#3B70F2" }
        let r = Int((rgb.redComponent * 255.0).rounded())
        let g = Int((rgb.greenComponent * 255.0).rounded())
        let b = Int((rgb.blueComponent * 255.0).rounded())
        return String(format: "#%02X%02X%02X", max(0, min(255, r)), max(0, min(255, g)), max(0, min(255, b)))
    }

    static func color(fromHex hex: String) -> Color {
        let cleaned = normalizedHex(hex).dropFirst() // strip #
        guard cleaned.count == 6, let value = UInt32(cleaned, radix: 16) else {
            return color(at: 0)
        }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b)
    }

    static func matches(_ lhs: Color, _ rhs: Color) -> Bool {
        hex(from: lhs) == hex(from: rhs)
    }

    private static func pinboardHexMap() -> [String: String] {
        UserDefaults.standard.dictionary(forKey: pinboardHexKey) as? [String: String] ?? [:]
    }

    private static func legacyPinboardIndexMap() -> [String: Int] {
        UserDefaults.standard.dictionary(forKey: legacyPinboardIndexKey) as? [String: Int] ?? [:]
    }

    private static func isValidHex(_ hex: String) -> Bool {
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = cleaned.hasPrefix("#") ? String(cleaned.dropFirst()) : cleaned
        return body.count == 6 && UInt32(body, radix: 16) != nil
    }

    private static func normalizedHex(_ hex: String) -> String {
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if cleaned.hasPrefix("#") { return cleaned }
        return "#\(cleaned)"
    }
}
