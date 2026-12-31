// Turns the printed lines of a PDF's pages back into paragraphs.
import Foundation

/// One printed line. An empty one marks a paragraph break.
struct PDFLine {
    var text = ""
    var fontSize = 0.0
    var isBold = false
    var isItalic = false
    /// Set for a line the document's outline names, which is a heading whatever its size.
    var isHeadingCandidate = false
    /// UTF-16 ranges in `text`.
    var emphasis: [(NSRange, Emphasis)] = []
}

struct PDFPageLines {
    let pageIndex: Int
    var lines: [PDFLine]
}

struct PDFText {
    var paragraphs: [Paragraph] = []
    /// For each page, the first paragraph that starts on it or, failing that, after it.
    var pageToParagraph: [Int: Int] = [:]
    /// The font size of each heading, by its index in `paragraphs`.
    var headingSizes: [Int: Double] = [:]
}

/// A line this much larger than the body text is a heading, if it is short.
private let headingScale = 1.25
private let maxHeadingLength = 120

/// Drops running headers and page numbers, joins wrapped lines and finds the headings.
func cleanPDFText(_ pages: [PDFPageLines]) -> PDFText {
    let median = medianFontSize(pages)
    let headingSize = median > 0 ? median * headingScale : .infinity
    let pages = strippingFurniture(pages, headingSize: headingSize)

    var builder = PDFParagraphs()
    var previousPage: Int?
    for page in pages {
        let lengths = page.lines.map(\.text.count).filter { $0 > 0 }.sorted()
        guard !lengths.isEmpty else { continue }
        let typical = lengths[lengths.count / 2]
        let followsOn = previousPage == page.pageIndex - 1
        previousPage = page.pageIndex

        var atTop = true
        var broken = false
        for line in page.lines {
            if line.text.isEmpty {
                broken = true
                continue
            }
            let isHeading =
                line.isHeadingCandidate
                || line.fontSize >= headingSize && line.text.count <= maxHeadingLength
            let joins =
                if atTop {
                    followsOn && !isHeading && builder.runsOn(into: line)
                } else {
                    !broken && builder.continues(with: line, isHeading: isHeading, typical: typical)
                }
            if joins {
                builder.append(line)
            } else {
                builder.start(line, isHeading: isHeading, page: page.pageIndex)
            }
            atTop = false
            broken = false
        }
    }
    return builder.finish(pages: pages.map(\.pageIndex))
}

/// The size of the middle character, so that many short lines of small print do not set it.
private func medianFontSize(_ pages: [PDFPageLines]) -> Double {
    let lines = pages.flatMap(\.lines).filter { $0.fontSize > 0 }.sorted { $0.fontSize < $1.fontSize }
    let total = lines.reduce(0) { $0 + $1.text.utf16.count }
    var seen = 0
    for line in lines {
        seen += line.text.utf16.count
        if seen * 2 >= total { return line.fontSize }
    }
    return 0
}

// MARK: Headers, footers and page numbers

/// The first and last lines with text in them.
private func edges(_ lines: [PDFLine]) -> Set<Int> {
    let first = lines.firstIndex { !$0.text.isEmpty }
    let last = lines.lastIndex { !$0.text.isEmpty }
    return Set([first, last].compactMap { $0 })
}

private func strippingPageNumbers(_ lines: [PDFLine]) -> [PDFLine] {
    let numbers = edges(lines).filter { isPageNumber(lines[$0].text) }
    return lines.indices.filter { !numbers.contains($0) }.map { lines[$0] }
}

/// What a running header or footer keeps from page to page.
private func unnumbered(_ text: String) -> String {
    text.filter { !$0.isNumber && !$0.isWhitespace }
}

/// Removes page numbers, and first and last lines that come back on enough pages. A line at
/// heading size is never taken for a header: "Chapter 1" and "Chapter 2" differ only in number.
private func strippingFurniture(_ pages: [PDFPageLines], headingSize: Double) -> [PDFPageLines] {
    var pages = pages
    for index in pages.indices {
        pages[index].lines = strippingPageNumbers(pages[index].lines)
    }
    func furniture(_ lines: [PDFLine]) -> [(index: Int, key: String)] {
        edges(lines).compactMap { index in
            let key = unnumbered(lines[index].text)
            return key.isEmpty || lines[index].fontSize >= headingSize ? nil : (index, key)
        }
    }
    var counts: [String: Int] = [:]
    for page in pages {
        for key in Set(furniture(page.lines).map(\.key)) {
            counts[key, default: 0] += 1
        }
    }
    let repeated = Set(counts.filter { $0.value >= 3 && $0.value * 5 >= pages.count * 2 }.keys)
    for index in pages.indices {
        let lines = pages[index].lines
        let found = Set(furniture(lines).filter { repeated.contains($0.key) }.map(\.index))
        if found.isEmpty { continue }
        // A header may have hidden a page number behind it.
        pages[index].lines = strippingPageNumbers(
            lines.indices.filter { !found.contains($0) }.map { lines[$0] })
    }
    return pages
}

/// Whether a line is nothing but a page number: "12", "xiv", "Page 3 of 9", "12 / 40", "- 12 -".
private func isPageNumber(_ text: String) -> Bool {
    if let match = text.wholeMatch(of: /[-–—]\s*([0-9]{1,4}|[A-Za-z]+)\s*[-–—]/) {
        return isNumeral(match.1)
    }
    if text.wholeMatch(of: /(?i:page)\s+[0-9]{1,4}(\s+(of|\/)\s+[0-9]{1,4})?/) != nil { return true }
    if text.wholeMatch(of: /[0-9]{1,4}\s*\/\s*[0-9]{1,4}/) != nil { return true }
    return isNumeral(text[...])
}

/// An Arabic number, or a well-formed Roman one in a single case.
private func isNumeral(_ text: Substring) -> Bool {
    if text.wholeMatch(of: /[0-9]{1,4}/) != nil { return true }
    guard !text.isEmpty, text == text.lowercased() || text == text.uppercased() else { return false }
    return text.lowercased().wholeMatch(
        of: /m{0,3}(cm|cd|d?c{0,3})(xc|xl|l?x{0,3})(ix|iv|v?i{0,3})/) != nil
}

// MARK: Joining lines

func endsSentence(_ text: String) -> Bool {
    guard let last = text.last else { return false }
    return ".!?:\"'”’)".contains(last)
}

private func startsLowercase(_ text: String) -> Bool {
    text.first { $0.isLetter || $0.isNumber }?.isLowercase ?? false
}

private func startsWithBullet(_ text: String) -> Bool {
    text.first.map("•◦▪▫‣●○■□∙".contains) ?? false
}

/// Markers that running text can also begin a line with, so they need a finished line before.
private func startsWithListMarker(_ text: String) -> Bool {
    // Most lines begin with a letter, and matching every one is slow.
    guard let first = text.first, !first.isLetter else { return false }
    return text.prefixMatch(of: /([-–*]|[0-9]{1,3}[.)]|\([0-9A-Za-z]{1,3}\))\s/) != nil
}

/// Whether a line opens an item of a list, bulleted or numbered.
func startsListItem(_ text: String) -> Bool {
    startsWithBullet(text) || startsWithListMarker(text)
}

private struct PDFParagraphs {
    private var result = PDFText()
    private var text = ""
    private var emphasis: [(NSRange, Emphasis)] = []
    private var isHeading = false
    private var last = PDFLine()
    private var inList = false

    /// Whether a paragraph cut off at the foot of a page goes on with `line`.
    func runsOn(into line: PDFLine) -> Bool {
        !text.isEmpty && !isHeading && !endsSentence(text) && startsLowercase(line.text)
    }

    /// Whether `line`, lower on the same page, belongs to the paragraph. `typical` is the usual
    /// length of a line there.
    func continues(with line: PDFLine, isHeading next: Bool, typical: Int) -> Bool {
        if text.isEmpty || next != isHeading { return false }
        if isHeading {
            // A long heading wraps; two that the outline names are two.
            return !line.isHeadingCandidate && !last.isHeadingCandidate
                && abs(line.fontSize - last.fontSize) < 0.5
        }
        if startsWithBullet(line.text) { return false }
        let finished = endsSentence(last.text)
        if startsWithListMarker(line.text) && (finished || inList) { return false }
        return !(finished && last.text.count * 4 < typical * 3)
    }

    mutating func start(_ line: PDFLine, isHeading: Bool, page: Int) {
        close()
        if result.pageToParagraph[page] == nil {
            result.pageToParagraph[page] = result.paragraphs.count
        }
        self.isHeading = isHeading
        if isHeading { result.headingSizes[result.paragraphs.count] = line.fontSize }
        inList = startsListItem(line.text)
        text = line.text
        emphasis = line.emphasis
        last = line
    }

    /// Adds a wrapped line after a space, or, where a word was broken at a hyphen, directly.
    mutating func append(_ line: PDFLine) {
        var separator = " "
        var removed = 0
        if let end = text.unicodeScalars.last, "-\u{AD}\u{2010}".unicodeScalars.contains(end),
            text.dropLast().last?.isLetter == true
        {
            separator = ""
            if end == "\u{AD}" || startsLowercase(line.text) {
                text.unicodeScalars.removeLast()
                removed = 1
            }
        }
        let oldEnd = text.utf16.count
        if removed > 0 {
            emphasis = emphasis.compactMap { range, kind in
                let length = min(NSMaxRange(range), oldEnd) - range.location
                return length > 0 ? (NSRange(location: range.location, length: length), kind) : nil
            }
        }
        text += separator
        let offset = text.utf16.count
        text += line.text
        for (range, kind) in line.emphasis {
            let moved = NSRange(location: range.location + offset, length: range.length)
            // Emphasis that runs over the line break stays in one piece.
            if range.location == 0,
                let index = emphasis.lastIndex(where: { $0.1 == kind }),
                NSMaxRange(emphasis[index].0) == oldEnd
            {
                emphasis[index].0.length = NSMaxRange(moved) - emphasis[index].0.location
            } else {
                emphasis.append((moved, kind))
            }
        }
        last = line
    }

    private mutating func close() {
        if text.isEmpty { return }
        result.paragraphs.append(
            Paragraph(kind: isHeading ? .heading : .text, text: text, emphasis: emphasis))
        text = ""
    }

    mutating func finish(pages: [Int]) -> PDFText {
        close()
        var following: Int?
        for page in pages.reversed() {
            following = result.pageToParagraph[page] ?? following
            result.pageToParagraph[page] = following
        }
        return result
    }
}
