// Turns a PDF file into a Book: lines from each page, chapters from the outline or the headings.
import CoreText
import CryptoKit
import Foundation
import PDFKit
internal import PDFKitShim

/// PDFKit builds a page's fonts in a way that is not safe from two threads at once: it then raises for
/// a nil font. Reading one page at a time makes that rare, though not impossible.
private let layout = NSLock()

/// How often a page is asked for its fonts. A page that raised has read when asked again.
private let attributedAttempts = 3

/// The largest PDF that is read.
let maxPDFSize = 200 * 1024 * 1024
/// How many outline entries are read, so that a looping outline comes to an end.
private let maxOutlineItems = 10_000

/// Reads a PDF file that has text in it. The book's id is the file's SHA-256. Throws
/// `ImportError`, or the system's own error if the file cannot be read.
public func importPDF(at url: URL) throws -> Book {
    let data = try Data(contentsOf: url, options: .mappedIfSafe)
    return try importPDF(data: data, fileName: url.deletingPathExtension().lastPathComponent)
}

/// The same from memory. `fileName` is the title of a document that names none, and `id` takes
/// the place of the SHA-256.
func importPDF(
    data: Data, fileName: String, id: String? = nil, maxFileSize: Int = maxPDFSize
) throws -> Book {
    if data.count > maxFileSize { throw ImportError.tooLarge }
    guard hasPDFHeader(data) else { throw ImportError.notAPDF }
    guard let document = PDFDocument(data: data) else { throw ImportError.damaged }
    if document.isLocked { throw ImportError.copyProtected }
    if document.pageCount == 0 { throw ImportError.damaged }

    var budget = maxOutlineItems
    let outline = document.outlineRoot.map { readOutline($0, in: document, depth: 0, &budget) } ?? []
    var labels: [Int: Set<String>] = [:]
    collectLabels(outline, into: &labels)

    var hasLoggedPlainPage = false
    let pages = try (0..<document.pageCount).map { index in
        try Task.checkCancellation()
        // PDFKit leaves much behind for each page.
        return autoreleasepool {
            let read = layout.withLock { document.page(at: index).map { readLines($0) } }
            if read?.isPlain == true && !hasLoggedPlainPage {
                NSLog("PDFKit gave no fonts for page %d; such pages are read without them.", index + 1)
                hasLoggedPlainPage = true
            }
            var lines = read?.lines ?? []
            if let wanted = labels[index] {
                for line in lines.indices where reads(lines[line].text, asOneOf: wanted) {
                    lines[line].isHeadingCandidate = true
                }
            }
            return PDFPageLines(pageIndex: index, lines: lines)
        }
    }
    let text = cleanPDFText(pages)
    guard text.paragraphs.contains(where: { !$0.words.isEmpty }) else {
        throw ImportError.noReadableText
    }

    let attribute = document.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String
    let named = attribute?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let title = named.isEmpty ? fileName : named
    let (chapters, toc) = contents(of: text, outline: outline, title: title)
    let id = id ?? SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    return Book(id: id, title: title, chapters: chapters, toc: toc)
}

/// The format lets other bytes come ahead of the header.
func hasPDFHeader(_ data: Data) -> Bool {
    data.prefix(1024).range(of: Data("%PDF-".utf8)) != nil
}

// MARK: The lines of a page

/// The page's text with its fonts or, where PDFKit will not give them, without. `isPlain` says that
/// there was text to read and it came without.
func attributedText(
    of page: PDFPage, reading read: (PDFPage) -> NSAttributedString? = { FRAttributedString($0) }
) -> (text: NSAttributedString, isPlain: Bool) {
    for _ in 0..<attributedAttempts {
        if let text = read(page) { return (text, false) }
    }
    let plain = page.string ?? ""
    return (NSAttributedString(string: plain), !plain.isEmpty)
}

/// The page's text as printed lines, with an empty one wherever the layout shows a new paragraph. A
/// line without a font has size 0, so it is never taken for a heading by its size.
func readLines(
    _ page: PDFPage, reading read: (PDFPage) -> NSAttributedString? = { FRAttributedString($0) }
) -> (lines: [PDFLine], isPlain: Bool) {
    let (attributed, isPlain) = attributedText(of: page, reading: read)
    let string = attributed.string as NSString
    let transform = page.transform(for: .cropBox)
    var lines: [PDFLine] = []
    var boxes: [CGRect] = []
    string.enumerateSubstrings(
        in: NSRange(location: 0, length: string.length), options: [.byLines, .substringNotRequired]
    ) { _, range, _, _ in
        var line = makeLine(attributed, range)
        if line.text.isEmpty { return }
        // `characterBounds(at:)` does not count newlines, so its indexes are not the string's.
        let selection = page.selection(for: range)
        var box = selection?.bounds(for: page).applying(transform) ?? .null
        // A far taller box than the letters can be a margin stamp that PDFKit has run into a
        // line of the text, which its own lines by place tell apart.
        let isTall = line.fontSize > 0 && !box.isNull && box.height > line.fontSize * 3
        if isTall, let parts = selection?.selectionsByLine(), parts.count > 1 {
            for part in parts {
                for number in 0..<part.numberOfTextRanges(on: page) {
                    line = makeLine(attributed, part.range(at: number, on: page))
                    box = part.bounds(for: page).applying(transform)
                    if line.text.isEmpty { continue }
                    lines.append(line)
                    boxes.append(box)
                }
            }
            return
        }
        lines.append(line)
        boxes.append(box)
    }
    removeSidewaysLines(&lines, &boxes)
    for index in paragraphBreaks(lines, boxes).reversed() {
        lines.insert(PDFLine(), at: index)
    }
    return (lines, isPlain)
}

/// Leaves out lines set at right angles to the rest of the page, such as the stamp down the margin
/// of an arXiv paper. Where they are most of the page, it is the page that is turned.
private func removeSidewaysLines(_ lines: inout [PDFLine], _ boxes: inout [CGRect]) {
    let sideways = lines.indices.filter {
        lines[$0].text.count >= 4 && !boxes[$0].isNull && boxes[$0].height > boxes[$0].width * 3
    }
    let turned = sideways.reduce(0) { $0 + lines[$1].text.count }
    guard turned * 2 < lines.reduce(0, { $0 + $1.text.count }) else { return }
    for index in sideways.reversed() {
        lines.remove(at: index)
        boxes.remove(at: index)
    }
}

/// Spells out the joined letters such as "ﬁ" that a font sets, which a voice may not read.
private func unligated(_ text: String) -> String {
    let ligatures: ClosedRange<Unicode.Scalar> = "\u{FB00}"..."\u{FB06}"
    guard text.unicodeScalars.contains(where: ligatures.contains) else { return text }
    return text.unicodeScalars.map {
        ligatures.contains($0) ? String($0).precomposedStringWithCompatibilityMapping : String($0)
    }.joined()
}

/// One line's text, its spaces collapsed, with the size of most of it and its bold and italic.
private func makeLine(_ source: NSAttributedString, _ range: NSRange) -> PDFLine {
    var line = PDFLine()
    var length = 0  // of `line.text`, in UTF-16 units
    var pendingSpace = false
    var sizes: [Double: Int] = [:]
    var bold = 0
    var italic = 0
    source.enumerateAttribute(NSAttributedString.Key("NSFont"), in: range) { value, run, _ in
        var size = 0.0
        var traits: CTFontSymbolicTraits = []
        if let value, CFGetTypeID(value as CFTypeRef) == CTFontGetTypeID() {
            let font = value as! CTFont
            size = Double(CTFontGetSize(font))
            traits = CTFontGetSymbolicTraits(font)
        }
        for scalar in unligated((source.string as NSString).substring(with: run)).unicodeScalars {
            if scalar.properties.isWhitespace || scalar.properties.generalCategory == .control {
                pendingSpace = true
                continue
            }
            let previousEnd = length
            if pendingSpace && length > 0 {
                line.text.append(" ")
                length += 1
            }
            pendingSpace = false
            let start = length
            line.text.unicodeScalars.append(scalar)
            length += UTF16.width(scalar)
            let width = length - start
            sizes[size, default: 0] += width
            for (trait, kind) in [(CTFontSymbolicTraits.boldTrait, Emphasis.bold), (.italicTrait, .italic)]
            where traits.contains(trait) {
                if kind == .bold { bold += width } else { italic += width }
                if let index = line.emphasis.lastIndex(where: { $0.1 == kind }),
                    NSMaxRange(line.emphasis[index].0) >= previousEnd
                {
                    line.emphasis[index].0.length = length - line.emphasis[index].0.location
                } else {
                    line.emphasis.append((NSRange(location: start, length: width), kind))
                }
            }
        }
    }
    line.fontSize = sizes.max { ($0.value, $0.key) < ($1.value, $1.key) }?.key ?? 0
    let letters = sizes.values.reduce(0, +)
    line.isBold = bold > 0 && bold == letters
    line.isItalic = italic * 2 > letters
    return line
}

/// The lines that open a paragraph, going by where they are printed: after a wider gap than the
/// page usually leaves, or indented. Only a line set below the one before, in the same column, is
/// judged, so that a new column is not taken for a break.
private func paragraphBreaks(_ lines: [PDFLine], _ boxes: [CGRect]) -> [Int] {
    func isBelow(_ index: Int) -> Bool {
        guard index > 0, index < boxes.count else { return false }
        let (above, box) = (boxes[index - 1], boxes[index])
        return !above.isNull && !box.isNull && box.midY < above.minY
            && box.minX < above.maxX && above.minX < box.maxX
    }
    func gap(_ index: Int) -> CGFloat { boxes[index - 1].minY - boxes[index].maxY }

    let gaps = boxes.indices.filter(isBelow).map(gap).sorted()
    if gaps.isEmpty { return [] }
    let usual = gaps[(gaps.count - 1) / 2]
    return boxes.indices.filter { index in
        guard isBelow(index) else { return false }
        let (above, box) = (boxes[index - 1], boxes[index])
        let height = min(above.height, box.height)
        if gap(index) - usual > height * 0.3 { return true }
        // A list item's later lines are indented too.
        if startsListItem(lines[index - 1].text) { return false }
        let indent = height * 0.8
        if box.minX - above.minX > indent {
            // The first line of a paragraph, unless the lines after it are indented as much.
            return !isBelow(index + 1) || box.minX - boxes[index + 1].minX > indent
        }
        // A paragraph of one line leaves the next as indented as itself. So does the last line of
        // a list item, which only a finished sentence before it tells apart.
        return box.minX > above.minX - indent && isBelow(index + 1)
            && box.minX - boxes[index + 1].minX > indent && endsSentence(lines[index - 1].text)
    }
}

// MARK: The outline

private struct OutlineItem {
    let title: String
    let page: Int?
    let children: [OutlineItem]
}

private func readOutline(
    _ parent: PDFOutline, in document: PDFDocument, depth: Int, _ budget: inout Int
) -> [OutlineItem] {
    var items: [OutlineItem] = []
    var index = 0
    while depth < maxContentsDepth, budget > 0, index < parent.numberOfChildren {
        budget -= 1
        defer { index += 1 }
        guard let child = parent.child(at: index) else { continue }
        let destination = child.destination ?? (child.action as? PDFActionGoTo)?.destination
        var page = destination?.page.map { document.index(for: $0) }
        if let found = page, !(0..<document.pageCount).contains(found) { page = nil }
        let title = (child.label ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        items.append(
            OutlineItem(
                title: title, page: page,
                children: readOutline(child, in: document, depth: depth + 1, &budget)))
    }
    return items
}

private func collectLabels(_ items: [OutlineItem], into labels: inout [Int: Set<String>]) {
    for item in items {
        let key = headingKey(item.title)
        if let page = item.page, !key.isEmpty { labels[page, default: []].insert(key) }
        collectLabels(item.children, into: &labels)
    }
}

/// A heading as compared with an outline label: without its section number, case or spacing.
private func headingKey(_ text: String) -> String {
    let number =
        /((chapter|section|part|appendix)\s+([0-9]+|[ivxl]+|[a-z])|[0-9]+|[ivxl]+(?=[.)])|[a-z](?=\.))(\.[0-9]+)*[.):]?\s+/
        .ignoresCase()
    var rest = text[...]
    if let match = rest.prefixMatch(of: number) { rest = rest[match.range.upperBound...] }
    return rest.lowercased().filter { $0.isLetter || $0.isNumber }
}

/// Whether `headingKey` of `text` is among `keys`. A key is the end of the text's letters and
/// digits, which is quick to tell, where working out the key of every line is not.
private func reads(_ text: String, asOneOf keys: Set<String>) -> Bool {
    let plain = text.lowercased().filter { $0.isLetter || $0.isNumber }
    return keys.contains(where: plain.hasSuffix) && keys.contains(headingKey(text))
}

/// Places each entry at the paragraph on its page that reads like its label, else at the first
/// that starts there or later. An entry that leads nowhere takes its first child's place.
private func marks(_ items: [OutlineItem], in text: PDFText, taken: inout Set<Int>) -> [Mark] {
    items.map { item in
        var start: Int?
        if let page = item.page, let first = text.pageToParagraph[page] {
            let end = text.pageToParagraph[page + 1] ?? text.paragraphs.count
            let key = headingKey(item.title)
            let match = (first..<max(first, end)).first {
                !taken.contains($0) && reads(text.paragraphs[$0].text, asOneOf: [key])
            }
            if let match, !key.isEmpty {
                taken.insert(match)
                start = match
            } else if first < text.paragraphs.count {
                start = first
            }
        }
        let children = marks(item.children, in: text, taken: &taken)
        return Mark(
            title: item.title, file: nil, start: start ?? children.compactMap(\.start).first,
            children: children)
    }
}

// MARK: Chapters

private func contents(of text: PDFText, outline: [OutlineItem], title: String) -> (
    chapters: [Chapter], toc: [TOCEntry]
) {
    var taken: Set<Int> = []
    var list = marks(outline, in: text, taken: &taken)

    // Each top entry is a chapter, unless one entry wraps them all: then its children are.
    var top = list
    var wrappers: [Mark] = []
    while top.count == 1, !top[0].children.isEmpty {
        wrappers.append(top[0])
        top = top[0].children
    }
    var starts = top.flatMap(chapterStarts)
    for wrapper in wrappers.reversed() {
        // What comes ahead of the first chapter stays under the wrapper's name.
        if let start = wrapper.start, starts.allSatisfy({ start < $0.start }) {
            starts.insert((start, wrapper.title), at: 0)
        }
    }

    if tocEntries(list, depth: 0, chapterStarts: [0]).isEmpty {
        (list, starts) = headingMarks(text)
        if list.isEmpty {
            list = [Mark(title: title, file: nil, start: 0, children: [])]
            starts = [(0, title)]
        }
    }
    let (chapters, firsts) = divide(text.paragraphs, fileStarts: [0], at: starts, bookTitle: title)
    return (chapters, tocEntries(list, depth: 0, chapterStarts: firsts))
}

/// A contents list made of the headings. Those of the largest size that comes more than once, or
/// larger, start chapters, and smaller ones are listed beneath them.
private func headingMarks(_ text: PDFText) -> (marks: [Mark], starts: [(start: Int, title: String)]) {
    let sizes = text.headingSizes.values.map { ($0 * 2).rounded() / 2 }
    let repeated = Dictionary(grouping: sizes) { $0 }.filter { $0.value.count > 1 }.keys.max()
    guard let major = repeated ?? sizes.min() else { return ([], []) }

    var groups: [(start: Int, below: [Mark])] = []
    var orphans: [Mark] = []
    var starts: [(start: Int, title: String)] = []
    var previous: Int?
    for (index, size) in text.headingSizes.sorted(by: { $0.key < $1.key }) {
        let heading = text.paragraphs[index].text
        if (size * 2).rounded() / 2 >= major {
            // Of headings on end, such as a number and a name, the first starts the chapter.
            if previous != index - 1 { starts.append((index, heading)) }
            previous = index
            groups.append((index, []))
        } else {
            let mark = Mark(title: heading, file: nil, start: index, children: [])
            if groups.isEmpty {
                orphans.append(mark)
            } else {
                groups[groups.count - 1].below.append(mark)
            }
        }
    }
    let marks = groups.map {
        Mark(title: text.paragraphs[$0.start].text, file: nil, start: $0.start, children: $0.below)
    }
    return (orphans + marks, starts)
}
