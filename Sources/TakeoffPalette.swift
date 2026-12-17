import AppKit

/// The icon's spectrum is for light and motion. Small symbols and labels use
/// darker tones on light glass, and lighter tones on dark glass.
enum TakeoffPalette {
    static let aqua = rgb(0x25E8E5)
    static let sky = rgb(0x139BFF)
    static let cobalt = rgb(0x3548F5)
    static let violet = rgb(0x854FFC)
    static let orchid = rgb(0xF279DC)

    static let voice = adaptive(light: 0x006A80, dark: 0x4FEAE6)
    static let accent = adaptive(light: 0x4138C7, dark: 0xB8AEFF)
    static let action = rgb(0x4739D6) // White label in either appearance.

    private static func adaptive(light: Int, dark: Int) -> NSColor {
        NSColor(name: nil) { appearance in
            rgb(appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light)
        }
    }

    private static func rgb(_ hex: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
}
