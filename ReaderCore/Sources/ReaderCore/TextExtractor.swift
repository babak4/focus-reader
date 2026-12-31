// Turns one HTML or XHTML document into paragraphs of plain text.
import Foundation
import SwiftSoup

private let blockTags: Set<String> = [
    "address", "article", "aside", "blockquote", "body", "caption", "center", "dd", "details",
    "dir", "div", "dl", "dt", "fieldset", "figcaption", "figure", "footer", "form", "h1", "h2",
    "h3", "h4", "h5", "h6", "header", "hgroup", "hr", "html", "li", "main", "menu", "nav", "ol",
    "p", "pre", "section", "summary", "table", "ul",
]
private let headingTags: Set<String> = ["h1", "h2", "h3", "h4", "h5", "h6"]
private let italicTags: Set<String> = ["cite", "dfn", "em", "i"]
private let boldTags: Set<String> = ["b", "strong"]
/// `epub:type` or `data-type` values and DPUB-ARIA roles of footnotes and the sections that
/// collect them.
private let noteBodyTypes: Set<String> = [
    "endnote", "endnotes", "footnote", "footnotes", "rearnote", "rearnotes",
]
private let noteBodyRoles: Set<String> = ["doc-endnote", "doc-endnotes", "doc-footnote"]
/// Class names of note bodies in books that mark them no other way.
private let noteBodyClasses = ["footnote", "footnotes"]
/// Class names that books give to a printed page number.
private let pageNumberClasses = ["page-number", "pageno", "pagenum"]
/// Class names that books give to the marker pointing at a note.
private let noteMarkerClasses = [
    "fnanchor", "footnote-ref", "footnote-reference", "footnoteref", "noteref",
]
/// Elements whose contents are never shown.
private let skippedTags: Set<String> = [
    "audio", "head", "script", "style", "table", "template", "title", "video",
]

/// Returns a document's paragraphs, and for each element id the index of the paragraph
/// it is in, or of the next one if it is between paragraphs. That index equals
/// `paragraphs.count` when nothing follows.
func extractParagraphs(html: String) throws -> (paragraphs: [Paragraph], anchors: [String: Int]) {
    let result = try extractParagraphs(from: SwiftSoup.parse(html))
    return (result.paragraphs, result.anchors)
}

/// The same for one element and what is in it. Also returns the level, 1 to 6, of each heading,
/// by its index in `paragraphs`, for the depth of a contents list.
func extractParagraphs(from element: Element) throws -> (
    paragraphs: [Paragraph], anchors: [String: Int], headingLevels: [Int: Int]
) {
    var builder = ParagraphBuilder()
    try builder.walk(element)
    return builder.finish()
}

private struct ParagraphBuilder {
    private var paragraphs: [Paragraph] = []
    private var anchors: [String: Int] = [:]
    private var headingLevels: [Int: Int] = [:]
    /// Ids seen since the last text or image, waiting to learn which paragraph follows.
    private var pendingAnchors: [String] = []

    // The paragraph being built.
    private var text = ""
    private var length = 0  // of `text`, in UTF-16 units
    private var emphasis: [(NSRange, Emphasis)] = []
    private var pendingSpace = false
    private var pendingGap = false  // from a spacer, which a number may not be split by
    private var lineBreaks = 0  // in a row
    private var images = 0  // met after some text, so noted once it ends

    /// The levels of the enclosing headings, the innermost last.
    private var headings: [Int] = []
    // How many enclosing elements of each sort.
    private var italicDepth = 0
    private var boldDepth = 0

    mutating func walk(_ node: Node) throws {
        if let textNode = node as? TextNode {
            append(textNode.getWholeText())
        } else if let element = node as? Element {
            try walk(element)
        }
    }

    private mutating func walk(_ element: Element) throws {
        // Page numbers and hidden elements can sit mid-sentence, so neither may even end a
        // paragraph.
        if try element.hasAttr("hidden") || isPageNumber(element) {
            noteAnchor(element)
            try noteAnchors(inside: element)
            return
        }
        let tag = element.tagName().lowercased()
        let isBlock = blockTags.contains(tag)
        if isBlock { flush() }
        noteAnchor(element)

        if try skippedTags.contains(tag) || isFootnoteBody(element)
            || isFootnoteMarker(element, tag: tag)
        {
            try noteAnchors(inside: element)
            return
        }
        switch tag {
        case "br":
            addLineBreak()
        case "img" where isCalloutNumber(element):
            break
        case "img", "image":
            addImage()
        case "svg":
            // A drawing's own labels are not book text; a wrapped picture is noted.
            try noteAnchors(inside: element)
            if try !element.select("image, img").isEmpty() { addImage() }
        case "span" where isSpacer(element):
            pendingGap = true
        default:
            let heading = headingTags.contains(tag) ? Int(tag.dropFirst()) : nil
            let italic = italicTags.contains(tag) ? 1 : 0
            let bold = boldTags.contains(tag) ? 1 : 0
            if let heading { headings.append(heading) }
            italicDepth += italic
            boldDepth += bold
            for child in element.getChildNodes() {
                try walk(child)
            }
            // Flush while still counted as a heading.
            if isBlock { flush() }
            if heading != nil { headings.removeLast() }
            italicDepth -= italic
            boldDepth -= bold
        }
    }

    /// Some books draw the gap after a list number or a label with an empty styled span.
    private func isSpacer(_ element: Element) -> Bool {
        guard let last = text.last, last.isNumber || last == "." || last == ":" else {
            return false
        }
        return element.getChildNodes().isEmpty && element.hasAttr("class")
            && !["id", "epub:type", "role"].contains(where: element.hasAttr)
    }

    mutating func finish() -> (
        paragraphs: [Paragraph], anchors: [String: Int], headingLevels: [Int: Int]
    ) {
        flush()
        resolveAnchors()
        return (paragraphs, anchors, headingLevels)
    }

    /// Adds a run of source text, collapsing whitespace to single spaces.
    private mutating func append(_ source: String) {
        for scalar in source.unicodeScalars {
            if scalar.properties.isWhitespace {
                pendingSpace = true
                continue
            }
            resolveAnchors()
            lineBreaks = 0
            let beforeSpace = length
            let gap = pendingGap && !(scalar.properties.numericType != nil && endsInNumber)
            if (pendingSpace || gap) && !text.isEmpty {
                text.append(" ")
                length += 1
            }
            pendingSpace = false
            pendingGap = false
            let start = length
            text.unicodeScalars.append(scalar)
            length += UTF16.width(scalar)
            if italicDepth > 0 { emphasise(.italic, from: start, joining: beforeSpace) }
            if boldDepth > 0 { emphasise(.bold, from: start, joining: beforeSpace) }
        }
    }

    /// Whether the text so far ends in a number, perhaps with its point or colon.
    private var endsInNumber: Bool {
        var end = text[...]
        if end.last == "." || end.last == ":" { end = end.dropLast() }
        return end.last?.isNumber == true
    }

    /// Marks the text from `start` to the end, extending a range that stopped just before it.
    private mutating func emphasise(_ kind: Emphasis, from start: Int, joining previousEnd: Int) {
        if let index = emphasis.lastIndex(where: { $0.1 == kind }),
            NSMaxRange(emphasis[index].0) >= previousEnd
        {
            emphasis[index].0.length = length - emphasis[index].0.location
        } else {
            emphasis.append((NSRange(location: start, length: length - start), kind))
        }
    }

    /// One break is a space; a second in a row ends the paragraph.
    private mutating func addLineBreak() {
        pendingSpace = true
        lineBreaks += 1
        if lineBreaks == 2 { flush() }
    }

    /// An image ahead of any text is noted at once; one among text waits until the text ends.
    private mutating func addImage() {
        resolveAnchors()
        lineBreaks = 0
        if text.isEmpty {
            appendImageNote()
        } else {
            images += 1
        }
    }

    private mutating func appendImageNote() {
        paragraphs.append(Paragraph(kind: .imageNote, text: "image skipped"))
    }

    /// Ends the current paragraph, if it has anything in it.
    private mutating func flush() {
        if !text.isEmpty {
            if let level = headings.last { headingLevels[paragraphs.count] = level }
            paragraphs.append(
                Paragraph(
                    kind: headings.isEmpty ? .text : .heading, text: text, emphasis: emphasis))
        }
        for _ in 0..<images {
            appendImageNote()
        }
        text = ""
        length = 0
        emphasis = []
        pendingSpace = false
        pendingGap = false
        lineBreaks = 0
        images = 0
    }

    private mutating func noteAnchor(_ element: Element) {
        let id = element.id()
        if !id.isEmpty { pendingAnchors.append(id) }
    }

    /// Keeps the ids of content that is left out, so that links to it still land nearby.
    private mutating func noteAnchors(inside element: Element) throws {
        for descendant in try element.select("[id]") where descendant !== element {
            noteAnchor(descendant)
        }
    }

    private mutating func resolveAnchors() {
        for id in pendingAnchors where anchors[id] == nil {
            anchors[id] = paragraphs.count
        }
        pendingAnchors = []
    }
}

/// The space-separated values of an attribute.
private func values(of attribute: String, on element: Element) throws -> [String] {
    try element.attr(attribute).split(whereSeparator: \.isWhitespace).map(String.init)
}

private func isFootnoteBody(_ element: Element) throws -> Bool {
    try values(of: "epub:type", on: element).contains(where: noteBodyTypes.contains)
        || values(of: "data-type", on: element).contains(where: noteBodyTypes.contains)
        || values(of: "role", on: element).contains(where: noteBodyRoles.contains)
        || noteBodyClasses.contains(where: element.hasClass)
}

private func isPageNumber(_ element: Element) throws -> Bool {
    try values(of: "epub:type", on: element).contains("pagebreak")
        || values(of: "role", on: element).contains("doc-pagebreak")
        || pageNumberClasses.contains(where: element.hasClass)
}

/// A note reference: marked as one, a link that is only a bracketed number or symbol,
/// or a link set in superscript.
private func isFootnoteMarker(_ element: Element, tag: String) throws -> Bool {
    if try values(of: "epub:type", on: element).contains("noteref")
        || values(of: "role", on: element).contains("doc-noteref")
    {
        return true
    }
    if ["a", "span", "sup"].contains(tag), noteMarkerClasses.contains(where: element.hasClass) {
        return true
    }
    if tag == "a", element.hasAttr("href"),
        try element.text().wholeMatch(of: /\s*\[\s*([0-9]+|[*†‡§‖¶#]+)\s*\]\s*/) != nil
    {
        return true
    }
    let partner: String
    switch tag {
    case "sup": partner = "a[href]"
    case "a" where element.hasAttr("href"): partner = "sup"
    default: return false
    }
    // Only brackets and the like may sit outside the link or superscript.
    return try !element.select(partner).isEmpty() && !hasWords(element, outside: partner)
}

/// A code callout: a picture of a number, no bigger than a letter.
private func isCalloutNumber(_ image: Element) -> Bool {
    let sizes = ["width", "height"].compactMap { Int((try? image.attr($0)) ?? "") }
    return sizes.count == 2 && sizes.allSatisfy { $0 <= 24 }
        && (try? image.attr("alt"))?.wholeMatch(of: /\s*[0-9]+\s*/) != nil
}

private func hasWords(_ element: Element, outside selector: String) throws -> Bool {
    try element.getChildNodes().contains { node in
        if let textNode = node as? TextNode {
            return textNode.getWholeText().contains { $0.isLetter || $0.isNumber }
        }
        guard let child = node as? Element, try !child.iS(selector) else { return false }
        return try hasWords(child, outside: selector)
    }
}
