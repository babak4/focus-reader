// Turns the printed lines of a PDF's pages back into paragraphs.
import Foundation

/// One printed line. An empty one marks a paragraph break.
struct PDFLine {
    var text = ""
    var fontSize = 0.0
    /// Every letter of it, where `isItalic` needs most, as only a line bold all through can be a
    /// heading by being so.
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
/// A line that is all bold, or named like a section, needs to be only this much larger, as the
/// headings of papers are.
private let minorHeadingScale = 1.1
/// How many lines of running head, or of foot, a page can have.
private let maxFurnitureLines = 4

/// Drops running headers and page numbers, joins wrapped lines and finds the headings.
func cleanPDFText(_ pages: [PDFPageLines]) -> PDFText {
    // Printed contents lists go first, so that they are neither headings nor edges of a page.
    let pages = pages.map { page in
        PDFPageLines(pageIndex: page.pageIndex, lines: page.lines.filter { !isContentsEntry($0.text) })
    }
    let median = medianFontSize(pages)
    let headingSize = median > 0 ? median * headingScale : .infinity
    let body = strippingFurniture(pages, headingSize: headingSize)
    // The margin allows for a size that is a hair under what it stands for.
    let minorSize = median > 0 ? median * minorHeadingScale - 0.01 : .infinity
    let headings = headingLines(body, headingSize: headingSize, minorSize: minorSize)

    var builder = PDFParagraphs()
    var previousPage: Int?
    for (pageNumber, page) in body.enumerated() {
        let lengths = page.lines.map(\.text.count).filter { $0 > 0 }.sorted()
        guard !lengths.isEmpty else { continue }
        let typical = lengths[lengths.count / 2]
        let followsOn = previousPage == page.pageIndex - 1
        previousPage = page.pageIndex

        var atTop = true
        var broken = false
        for (index, line) in page.lines.enumerated() {
            if line.text.isEmpty {
                broken = true
                continue
            }
            let isHeading = headings[pageNumber][index]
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
    return builder.finish(pages: body.map(\.pageIndex))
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

// MARK: Headings

/// Whether a line reads as the numbered or customary heading of a paper's section.
private func isSectionName(_ text: String) -> Bool {
    text.prefixMatch(of: /([0-9]{1,2}\.?|[A-Z]\.)([0-9]{1,2}\.?)*\s+\p{Lu}/) != nil
        || ["abstract", "acknowledgments", "acknowledgements", "references"].contains(text.lowercased())
}

/// Whether a line a little large is a heading by being bold or named like one, and stands by
/// itself rather than opening running text of its own size. PDFKit gives a stand-in for many an
/// embedded font, such as those of LaTeX, and the stand-in is never bold.
private func isMinorHeading(_ lines: [PDFLine], at index: Int, minorSize: Double) -> Bool {
    let line = lines[index]
    guard line.fontSize >= minorSize, line.isBold || isSectionName(line.text) else { return false }
    guard index + 1 < lines.count else { return true }
    let next = lines[index + 1]
    return next.text.isEmpty || next.isBold || abs(next.fontSize - line.fontSize) >= 0.5
}

/// Which lines are headings, by page and line. Large lines that run on are measured together, as
/// they are one piece of text, so that a lead or a pull quote in large type is not a heading.
private func headingLines(_ pages: [PDFPageLines], headingSize: Double, minorSize: Double) -> [[Bool]] {
    var result = pages.map { [Bool](repeating: false, count: $0.lines.count) }
    var run: [(page: Int, line: Int)] = []
    var length = 0
    var last = PDFLine()
    func closeRun() {
        if length <= maxHeadingLength {
            for place in run { result[place.page][place.line] = true }
        }
        run = []
        length = 0
    }
    for (number, page) in pages.enumerated() {
        let followsOn = number > 0 && pages[number - 1].pageIndex == page.pageIndex - 1
        var atTop = true
        var broken = false
        for (index, line) in page.lines.enumerated() {
            if line.text.isEmpty {
                broken = true
                continue
            }
            let isLarge =
                !line.isHeadingCandidate
                && (line.fontSize >= headingSize
                    || isMinorHeading(page.lines, at: index, minorSize: minorSize))
            let joins =
                isLarge && abs(line.fontSize - last.fontSize) < 0.5
                && (atTop
                    ? followsOn && !endsSentence(last.text) && startsLowercase(line.text) : !broken)
            if !joins { closeRun() }
            if isLarge {
                run.append((number, index))
                length += line.text.count + (length > 0 ? 1 : 0)
                last = line
            } else {
                result[number][index] = line.isHeadingCandidate
            }
            atTop = false
            broken = false
        }
    }
    closeRun()
    return result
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

/// How far a line's page number is ahead of the page's place in the file, which stays the same
/// from page to page where it counts them. In "1 of 9" it is the first number, else the last.
private func lead(of text: String, over page: Int) -> Int? {
    let numbers = text.split { !$0.isNumber }.compactMap { Int($0) }
    let number = text.contains(" of ") ? numbers.first : numbers.last
    return number.map { $0 - page }
}

/// A line of a printed contents list: dot leaders, then a page number.
private func isContentsEntry(_ text: String) -> Bool {
    // Most lines have too few dots to be worth matching.
    guard text.count(where: { $0 == "." }) >= 4,
        let match = text.firstMatch(of: /(\.\s*){4,}([0-9]{1,4}|[IVXLCDMivxlcdm]+)$/)
    else { return false }
    return isNumeral(match.2)
}

/// How many pages may lack a running head between two that have it, and how many pages that near
/// each other make one. Left and right pages often differ.
private let headerGap = 2
private let headerRun = 3

/// The pages among `found`, which is in order, that belong to a run of nearby ones.
private func clustered(_ found: [Int]) -> Set<Int> {
    var result: Set<Int> = []
    var run: [Int] = []
    for page in found {
        if let last = run.last, page - last > headerGap + 1 { run = [] }
        run.append(page)
        if run.count >= headerRun { result.formUnion(run) }
    }
    return result
}

/// Removes page numbers, and first and last lines that come back on enough pages: on much of the
/// document, or, as a head naming the chapter does, on several pages close together. It looks
/// again at the lines this uncovers, as a head or foot can be several lines. A line at
/// heading size is never taken for a header: "Chapter 1" and "Chapter 2" differ only in number.
/// Nor is a heading that the outline names, on the page it leads to, though its repeats are.
private func strippingFurniture(_ pages: [PDFPageLines], headingSize: Double) -> [PDFPageLines] {
    var pages = pages
    for index in pages.indices {
        pages[index].lines = strippingPageNumbers(pages[index].lines)
    }
    func furniture(_ page: PDFPageLines, exact: Bool) -> [(index: Int, key: String)] {
        edges(page.lines).flatMap { index -> [(index: Int, key: String)] in
            let text = page.lines[index].text
            let key = unnumbered(text)
            if key.isEmpty || page.lines[index].fontSize >= headingSize { return [] }
            // A label such as "[SP 800-28]" or "PL-2" is all in its number, so it must be the very
            // same, or else count the pages as "A-1" or "p. 1" at the foot of each does.
            guard key.count(where: \.isLetter) < 3 else { return [(index, exact ? text : key)] }
            var found = [(index, text)]
            if let ahead = lead(of: text, over: page.pageIndex) {
                // No line holds a newline, so this is none's own text.
                found.append((index, "\(key)\n\(ahead)"))
            }
            return found
        }
    }
    for pass in 0..<maxFurnitureLines {
        // Further in, only the very same words count: body text often differs just in its numbers.
        let exact = pass > 0
        var seen: [String: [Int]] = [:]
        for page in pages {
            for key in Set(furniture(page, exact: exact).map(\.key)) {
                seen[key, default: []].append(page.pageIndex)
            }
        }
        let repeated = seen.mapValues { found in
            found.count >= 3 && found.count * 5 >= pages.count * 2 ? Set(found) : clustered(found)
        }
        var removed = false
        for index in pages.indices {
            let lines = pages[index].lines
            let page = pages[index].pageIndex
            // Where a page has the name twice, the one at its edge is the running head.
            func isNamedHeading(at index: Int) -> Bool {
                let name = { (text: String) in exact ? text : unnumbered(text) }
                return lines[index].isHeadingCandidate
                    && lines.count {
                        $0.isHeadingCandidate && name($0.text) == name(lines[index].text)
                    } == 1
            }
            let found = Set(
                furniture(pages[index], exact: exact).filter {
                    repeated[$0.key]?.contains(page) == true && !isNamedHeading(at: $0.index)
                }.map(\.index))
            if found.isEmpty { continue }
            removed = true
            // A header may have hidden a page number behind it.
            pages[index].lines = strippingPageNumbers(
                lines.indices.filter { !found.contains($0) }.map { lines[$0] })
        }
        if !removed { break }
    }
    return pages
}

/// Whether a line is nothing but a page number: "12", "xiv", "Page 3 of 9", "12 / 40", "- 12 -".
private func isPageNumber(_ text: String) -> Bool {
    // A regex is costly to set up, so each is tried only on a line that begins as it would have to.
    guard let first = text.first, text.utf8.count <= 40 else { return false }
    if "-–—".contains(first),
        let match = text.wholeMatch(of: /[-–—]\s*([0-9]{1,4}|[A-Za-z]+)\s*[-–—]/)
    {
        return isNumeral(match.1)
    }
    if "pP".contains(first),
        text.wholeMatch(of: /(?i:page)\s+[0-9]{1,4}(\s+(of|\/)\s+[0-9]{1,4})?/) != nil
    {
        return true
    }
    if first.isNumber, text.wholeMatch(of: /[0-9]{1,4}(\s*\/\s*[0-9]{1,4})?/) != nil { return true }
    return isNumeral(text[...])
}

/// An Arabic number, or a well-formed Roman one in a single case.
private func isNumeral(_ text: Substring) -> Bool {
    if (1...4).contains(text.utf8.count), text.utf8.allSatisfy({ (48...57).contains($0) }) { return true }
    guard !text.isEmpty, text.allSatisfy({ "ivxlcdmIVXLCDM".contains($0) }),
        text == text.lowercased() || text == text.uppercased()
    else { return false }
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
    guard let first = text.first, first.isNumber || "-–*(".contains(first) else { return false }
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
