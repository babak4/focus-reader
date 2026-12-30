// How the reading window looks: the fonts on offer, the reader's choices and the colours.
import AppKit
import ReaderCore

/// The fonts on offer, which all come with macOS.
enum ReadingFont: String, CaseIterable {
    case georgia = "Georgia"
    case newYork = "New York"
    case sanFrancisco = "San Francisco"
    case verdana = "Verdana"

    func font(size: CGFloat, traits: NSFontDescriptor.SymbolicTraits) -> NSFont {
        let system = NSFont.systemFont(ofSize: size)
        let plain: NSFont =
            switch self {
            case .georgia, .verdana: NSFont(name: rawValue, size: size) ?? system
            case .newYork:
                system.fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: size) }
                    ?? system
            case .sanFrancisco: system
            }
        guard !traits.isEmpty else { return plain }
        let descriptor = plain.fontDescriptor.withSymbolicTraits(
            plain.fontDescriptor.symbolicTraits.union(traits))
        return NSFont(descriptor: descriptor, size: size) ?? plain
    }
}

/// How the text looks.
struct ReadingStyle: Equatable {
    let font: ReadingFont
    let size: Double
    let dark: Bool
    let linesAbove, linesBelow: Int

    init(_ settings: ReaderCore.Settings, systemDark: Bool) {
        font = ReadingFont(rawValue: settings.font) ?? .georgia
        size = settings.size
        dark = settings.dark ?? systemDark
        linesAbove = settings.linesAbove
        linesBelow = settings.linesBelow
    }

    var palette: Palette { dark ? .dark : .light }
}

struct Palette {
    let background, text, dim, soft, mark, line, panel: NSColor

    static var light: Palette {
        Palette(
            background: color(0xfaf8f3), text: color(0x24221e), dim: color(0xa39e93),
            soft: color(0x77726a), mark: color(0xffe08a), line: color(0xe2ddd2),
            panel: color(0xfffdf8))
    }

    static var dark: Palette {
        Palette(
            background: color(0x191a1c), text: color(0xe8e4db), dim: color(0x5e5d5a),
            soft: color(0x96938c), mark: color(0x6a4f14), line: color(0x303134),
            panel: color(0x232427))
    }

    private static func color(_ hex: Int) -> NSColor {
        NSColor(
            srgbRed: CGFloat(hex >> 16 & 0xff) / 255, green: CGFloat(hex >> 8 & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: 1)
    }
}
