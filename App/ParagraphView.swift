// The current paragraph, a few lines at a time, with the line being read held at a fixed height.
import AppKit
import ReaderCore
import SwiftUI

private let widestText: CGFloat = 620
private let textShare: CGFloat = 0.84
/// Line height as a multiple of the type size.
private let lineSpacing: CGFloat = 1.7
private let slideTime = 0.18
private let slideKey = "slide"
/// A jump further than this many lines slides in from this far.
private let longestSlide: CGFloat = 3

struct ParagraphView: NSViewRepresentable {
    let paragraph: Paragraph
    /// The word being read. Its chapter and paragraph tell one paragraph from another.
    let position: Position
    let style: ReadingStyle

    func makeNSView(context: Context) -> ParagraphPane {
        ParagraphPane()
    }

    func updateNSView(_ pane: ParagraphPane, context: Context) {
        pane.show(paragraph, at: position, style: style)
    }
}

/// Clips the text, which slides within it when the line being read changes.
final class ParagraphPane: NSView {
    private let canvas = ParagraphCanvas()

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = true
        canvas.wantsLayer = true
        canvas.layerContentsRedrawPolicy = .onSetNeedsDisplay
        addSubview(canvas)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    required init?(coder: NSCoder) {
        fatalError("Panes are never decoded")
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        canvas.setFrameSize(newSize)
        canvas.arrange()
    }

    func show(_ paragraph: Paragraph, at position: Position, style: ReadingStyle) {
        setAccessibilityValue(paragraph.text)
        switch canvas.show(paragraph, at: position, style: style) {
        case .stayed:
            break
        case .replaced:
            // Whatever was still sliding stops at once.
            canvas.layer?.removeAnimation(forKey: slideKey)
        case .moved(let distance):
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                slide(from: distance)
            }
        }
    }

    /// Draws the text as it now is, but starting `distance` below that and easing into place.
    private func slide(from distance: CGFloat) {
        let slide = CABasicAnimation(keyPath: "transform.translation.y")
        slide.fromValue = distance
        slide.toValue = 0
        slide.duration = slideTime
        slide.timingFunction = CAMediaTimingFunction(name: .easeOut)
        canvas.layer?.add(slide, forKey: slideKey)
    }
}

/// Draws the lines to be seen. The paragraph is laid out only when it, the style or the width
/// changes; a new word costs a redraw.
private final class ParagraphCanvas: NSView {
    enum Change {
        case stayed
        /// A new layout, which is not to be slid into.
        case replaced
        /// The text has moved up by this far.
        case moved(CGFloat)
    }

    private struct Key: Equatable {
        let chapter, paragraph: Int
        let text: String
        let style: ReadingStyle
        let width: CGFloat
    }

    private struct Line {
        let glyphs: NSRange
        /// The middle of the letters, from the top of the paragraph.
        let centre: CGFloat
    }

    private struct Layout {
        let key: Key
        /// Held because the layout manager does not keep it alive.
        let storage: NSTextStorage
        let manager: NSLayoutManager
        let container: NSTextContainer
        let lines: [Line]
        let markHeight: CGFloat
        let lineHeight: CGFloat
    }

    private var content: (paragraph: Paragraph, position: Position, style: ReadingStyle)?
    private var layout: Layout?
    private var currentLine = 0
    private var spotlit: NSRange?

    override var isFlipped: Bool { true }

    func show(_ paragraph: Paragraph, at position: Position, style: ReadingStyle) -> Change {
        content = (paragraph, position, style)
        return arrange()
    }

    /// Brings the layout, the spotlight and the current line up to date.
    @discardableResult func arrange() -> Change {
        guard let (paragraph, position, style) = content else { return .stayed }
        let width = min(widestText, (bounds.width * textShare).rounded())
        guard width > 0 else { return .stayed }
        needsDisplay = true

        let key = Key(
            chapter: position.chapter, paragraph: position.paragraph, text: paragraph.text,
            style: style, width: width)
        let isNew = layout?.key != key
        if isNew {
            layout = lay(out: paragraph, as: key)
            spotlit = nil
        }
        guard let layout else { return .replaced }
        spotlight(word: position.word, of: paragraph, in: layout, style: style)

        let line = line(of: position.word, in: paragraph, layout: layout)
        let previous = currentLine
        currentLine = line
        if isNew { return .replaced }
        if line == previous { return .stayed }
        let limit = longestSlide * layout.lineHeight
        let distance = layout.lines[line].centre - layout.lines[previous].centre
        return .moved(max(-limit, min(limit, distance)))
    }

    private func lay(out paragraph: Paragraph, as key: Key) -> Layout? {
        let style = key.style
        let size = CGFloat(style.size)
        let isHeading = paragraph.kind == .heading
        let font = style.font.font(size: size, traits: isHeading ? .bold : [])
        let lineHeight = (size * lineSpacing).rounded()

        let spacing = NSMutableParagraphStyle()
        spacing.minimumLineHeight = lineHeight
        spacing.maximumLineHeight = lineHeight
        // A paragraph with nothing to read is a note, and sits in the middle.
        spacing.alignment = paragraph.words.isEmpty ? .center : .natural

        let storage = NSTextStorage(string: paragraph.text, attributes: [
            .font: font, .paragraphStyle: spacing, .foregroundColor: style.palette.dim,
        ])
        for (range, emphasis) in paragraph.emphasis {
            var traits: NSFontDescriptor.SymbolicTraits = isHeading ? .bold : []
            traits.insert(emphasis == .bold ? .bold : .italic)
            // Bold within italic, or the reverse, keeps both.
            storage.enumerateAttribute(.font, in: range) { value, part, _ in
                let had = (value as? NSFont)?.fontDescriptor.symbolicTraits ?? []
                let both = traits.union(had.intersection([.bold, .italic]))
                storage.addAttribute(
                    .font, value: style.font.font(size: size, traits: both), range: part)
            }
        }

        let manager = NSLayoutManager()
        let container = NSTextContainer(
            size: NSSize(width: key.width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        manager.ensureLayout(for: container)

        var lines: [Line] = []
        let all = manager.glyphRange(for: container)
        manager.enumerateLineFragments(forGlyphRange: all) { rect, _, _, glyphs, _ in
            let baseline = rect.minY + manager.location(forGlyphAt: glyphs.location).y
            lines.append(Line(
                glyphs: glyphs, centre: baseline - (font.ascender + font.descender) / 2))
        }
        guard !lines.isEmpty else { return nil }
        return Layout(
            key: key, storage: storage, manager: manager, container: container, lines: lines,
            markHeight: font.ascender - font.descender + 2, lineHeight: lineHeight)
    }

    /// Brightens the sentence holding the word, leaving the layout as it is.
    private func spotlight(
        word: Int, of paragraph: Paragraph, in layout: Layout, style: ReadingStyle
    ) {
        guard let sentence = paragraph.sentences.first(where: { $0.contains(word) }) else { return }
        let start = paragraph.words[sentence.lowerBound].range.location
        let end = NSMaxRange(paragraph.words[sentence.upperBound - 1].range)
        let range = NSRange(location: start, length: end - start)
        guard range != spotlit else { return }
        if let spotlit {
            layout.manager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: spotlit)
        }
        layout.manager.addTemporaryAttribute(
            .foregroundColor, value: style.palette.text, forCharacterRange: range)
        spotlit = range
    }

    /// The line a word starts on.
    private func line(of word: Int, in paragraph: Paragraph, layout: Layout) -> Int {
        guard paragraph.words.indices.contains(word) else { return 0 }
        let glyph = layout.manager.glyphIndexForCharacter(at: paragraph.words[word].range.location)
        return layout.lines.firstIndex { NSLocationInRange(glyph, $0.glyphs) } ?? 0
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let layout, let (paragraph, position, style) = content else { return }
        let lines = layout.lines
        let anchor = (bounds.height / 2).rounded()

        let shown: ClosedRange<Int>
        let centre: CGFloat
        if paragraph.words.isEmpty {
            shown = 0...lines.count - 1
            centre = (lines[0].centre + lines[lines.count - 1].centre) / 2
        } else {
            /// How many whole lines fit between the current one and an edge.
            func capacity(_ space: CGFloat) -> Int {
                Int(max(0, space - layout.lineHeight / 2) / layout.lineHeight)
            }
            shown = visibleLines(
                count: lines.count, current: currentLine,
                above: style.linesAbove, below: style.linesBelow,
                capacityAbove: capacity(anchor), capacityBelow: capacity(bounds.height - anchor))
            centre = lines[currentLine].centre
        }
        let origin = NSPoint(
            x: ((bounds.width - layout.key.width) / 2).rounded(), y: anchor - centre)

        if paragraph.words.indices.contains(position.word) {
            let word = layout.manager.glyphRange(
                forCharacterRange: paragraph.words[position.word].range, actualCharacterRange: nil)
            style.palette.mark.setFill()
            for line in lines[shown] {
                let part = NSIntersectionRange(line.glyphs, word)
                guard part.length > 0 else { continue }
                let box = layout.manager.boundingRect(forGlyphRange: part, in: layout.container)
                let mark = NSRect(
                    x: origin.x + box.minX - 2,
                    y: origin.y + line.centre - layout.markHeight / 2,
                    width: box.width + 4, height: layout.markHeight)
                NSBezierPath(roundedRect: mark, xRadius: 4, yRadius: 4).fill()
            }
        }

        let first = lines[shown.lowerBound].glyphs.location
        let glyphs = NSRange(
            location: first, length: NSMaxRange(lines[shown.upperBound].glyphs) - first)
        layout.manager.drawGlyphs(forGlyphRange: glyphs, at: origin)
    }
}
