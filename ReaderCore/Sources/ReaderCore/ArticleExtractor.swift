// Finds the article in a web page, leaving out what surrounds it, and divides it into chapters.
import Foundation
import SwiftSoup

/// A heading in an article, by the index of its first paragraph.
typealias ArticleHeading = (index: Int, title: String, level: Int)

/// How much text outside links makes an `article` or `main` element the article without scoring.
private let minArticleLength = 200
/// How much of the page's text outside links such an element must hold.
private let minShare = 0.4
/// The score below which no block is believed to be the article.
private let minScore = 5.0

/// Returns a page's title, the article's paragraphs and its headings. `url` names a page that
/// has no title. Throws `ImportError.noReadableText` if there are no words.
func extractArticle(html: String, url: URL) throws -> (
    title: String, paragraphs: [Paragraph], headings: [ArticleHeading]
) {
    let document = try SwiftSoup.parse(html)
    // The title is often in what is about to be stripped.
    let title = try pageTitle(document) ?? addressTitle(url)
    guard let body = document.body() else { throw ImportError.noReadableText }
    try strip(body)
    let container = try mainContent(body)
    try removeCards(in: container)

    // An id on each heading tells where it starts, as one can come out as several paragraphs.
    let marker = "reader-heading-"
    for (number, heading) in try container.select("h1, h2, h3, h4, h5, h6").array().enumerated() {
        try heading.attr("id", marker + String(number))
    }
    var (paragraphs, anchors, levels) = try extractParagraphs(from: container)
    var starts = Set(anchors.filter { $0.key.hasPrefix(marker) }.values)

    // The page's own heading would say the title a second time.
    if let first = paragraphs.firstIndex(where: { $0.kind != .imageNote }), levels[first] == 1,
        comparable(paragraphs[first].text) == comparable(title)
    {
        paragraphs.remove(at: first)
        func moved(_ index: Int) -> Int { index > first ? index - 1 : index }
        levels[first] = nil
        levels = Dictionary(uniqueKeysWithValues: levels.map { (moved($0.key), $0.value) })
        starts.remove(first)
        starts = Set(starts.map(moved))
    }
    guard paragraphs.contains(where: { !$0.words.isEmpty }) else { throw ImportError.noReadableText }

    var headings: [ArticleHeading] = []
    var previous: Int?
    for (index, level) in levels.sorted(by: { $0.key < $1.key }) where !paragraphs[index].words.isEmpty {
        if previous == index - 1, !starts.contains(index), let last = headings.indices.last {
            headings[last].title += " " + paragraphs[index].text
        } else {
            headings.append((index, paragraphs[index].text, level))
        }
        previous = index
    }
    return (title, paragraphs, headings)
}

/// Two or more headings of the top level each start a chapter. The contents list nests the
/// headings by level, whether or not they do.
func articleContents(title: String, paragraphs: [Paragraph], headings: [ArticleHeading]) -> (
    chapters: [Chapter], toc: [TOCEntry]
) {
    // A heading that opens the text above all the others is a title, not the first section.
    var sections = headings[...]
    if let first = sections.first, first.index == 0,
        sections.dropFirst().allSatisfy({ $0.level > first.level })
    {
        sections = sections.dropFirst()
    }
    let top = sections.map(\.level).min()
    let tops = sections.filter { $0.level == top }
    let split = tops.count > 1
    let (chapters, firsts) = divide(
        paragraphs, fileStarts: [0],
        at: split ? tops.map { ($0.index, $0.title) } : [(0, title)], bookTitle: title)

    var marks = headingTree(headings[...])
    // The text ahead of the first chapter, or all of a text without headings, is listed too.
    if (split || headings.isEmpty) && headings.first?.index != 0 {
        marks.insert(Mark(title: title, file: nil, start: 0, children: []), at: 0)
    }
    return (chapters, tocEntries(marks, depth: 0, chapterStarts: firsts))
}

private func headingTree(_ headings: ArraySlice<ArticleHeading>) -> [Mark] {
    var marks: [Mark] = []
    var rest = headings
    while let heading = rest.popFirst() {
        let below = rest.prefix { $0.level > heading.level }
        rest = rest.dropFirst(below.count)
        marks.append(
            Mark(title: heading.title, file: nil, start: heading.index, children: headingTree(below)))
    }
    return marks
}

// MARK: The title

private func pageTitle(_ document: Document) throws -> String? {
    for selector in [
        "meta[property=og:title], meta[name=og:title]",
        "meta[name=twitter:title], meta[property=twitter:title]",
    ] {
        for meta in try document.select(selector) {
            let title = collapsed(try meta.attr("content"))
            if !title.isEmpty { return title }
        }
    }
    for heading in try document.select("article h1, main h1, [role=main] h1") {
        let title = collapsed(try heading.text())
        if !title.isEmpty { return title }
    }
    let element = try document.select("head > title").first() ?? document.select("title").first()
    let title = withoutSiteName(collapsed(try element?.text() ?? ""))
    return title.isEmpty ? nil : title
}

/// Drops the last part of "Title | Site" and the like. Only a separator with spaces around it
/// counts, so that a hyphenated word is left whole.
private func withoutSiteName(_ title: String) -> String {
    guard let separator = title.matches(of: /\s[|\-–—]\s/).last else { return title }
    let left = collapsed(String(title[..<separator.range.lowerBound]))
    return left.isEmpty ? title : left
}

private func addressTitle(_ url: URL) -> String {
    let host = url.host() ?? ""
    let name = url.deletingPathExtension().lastPathComponent
    return name.isEmpty || name == "/" ? host : "\(host)/\(name)"
}

private func collapsed(_ text: String) -> String {
    text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
}

private func comparable(_ text: String) -> String {
    collapsed(text).lowercased()
}

// MARK: What surrounds the article

private let strippedTags: Set<String> = [
    "aside", "button", "dialog", "footer", "form", "iframe", "input", "menu", "nav", "noscript",
    "select", "textarea",
]
/// Elements that never wrap a page, so that they go even when they are most of what it says, as
/// a "please turn on JavaScript" note can be.
private let controlTags: Set<String> = ["button", "iframe", "input", "noscript", "select", "textarea"]
private let strippedRoles: Set<String> = ["banner", "complementary", "contentinfo", "navigation"]
private let noiseNames: Set<String> = [
    "ad", "ads", "advert", "advertisement", "breadcrumb", "breadcrumbs", "comment", "comments",
    "cookie", "cookies", "newsletter", "promo", "related", "share", "sharing", "sidebar", "social",
    "subscribe",
]
/// Classes and ids of a comment section, which can well be longer than what it is about.
private let commentSections = "#comments, .comment, .comments, .comment-list, .comments-area"
private let headingSelector = "h1, h2, h3, h4, h5, h6"
private let mainSelector = "main, [role=main]"

/// The words of an element's classes and id: `relatedPosts` and `post-share` hold "related" and
/// "share", while "unrelated" and "shared" are words of their own.
private func nameTokens(_ element: Element) throws -> Set<String> {
    let names = try element.className() + " " + element.id()
    let spaced = names.replacing(/([a-z0-9])([A-Z])/) { "\($0.1) \($0.2)" }
    return Set(spaced.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
}

private func isInside(_ element: Element, _ test: (Element) throws -> Bool) rethrows -> Bool {
    var next = element.parent()
    while let parent = next {
        if try test(parent) { return true }
        next = parent.parent()
    }
    return false
}

private func strip(_ body: Element) throws {
    let pageLength = try body.text().count

    // What holds the article stays, whatever it is called. An article among the comments or the
    // related links is not it.
    let articles = try body.select("article").array().filter { article in
        try !isNoiseNamed(article)
            && !isInside(article) { outer in
                try outer !== body && outer.tagName() != "html"
                    && (["aside", "footer", "nav"].contains(outer.tagName())
                        || !nameTokens(outer).isDisjoint(with: ["comment", "comments", "related"]))
            }
    }
    var keep: [Element] = try body.select(mainSelector).array()
    if let lead = try longest(articles) { keep.append(lead.element) }
    var holders: Set<ObjectIdentifier> = []
    for element in keep {
        var next: Element? = element
        while let current = next {
            holders.insert(ObjectIdentifier(current))
            next = current.parent()
        }
    }

    for element in try body.getAllElements().array() where element !== body {
        guard try isNoise(element) else { continue }
        let tag = element.tagName()
        let mayWrapThePage = try !controlTags.contains(tag) && !element.iS(commentSections)
        let isKept =
            try holders.contains(ObjectIdentifier(element))
            || (tag == "article" && !element.hasClass("comment"))
            || (mayWrapThePage && element.text().count * 2 > pageLength)
        if !isKept {
            try element.remove()
        } else if tag == "form" {
            // Some sites wrap the whole page in one.
            try element.unwrap()
        }
    }
}

private func isNoise(_ element: Element) throws -> Bool {
    let tag = element.tagName()
    if strippedTags.contains(tag) { return true }
    if try strippedRoles.contains(element.attr("role").lowercased())
        || element.attr("aria-hidden").lowercased() == "true"
    {
        return true
    }
    if tag == "header" {
        return try !isInside(element) { try $0.tagName() == "article" || $0.iS(mainSelector) }
    }
    // A heading's id is made from its words, and code is marked up with names such as "comment".
    if try element.iS(headingSelector) || isInside(element, { ["code", "pre"].contains($0.tagName()) }) {
        return false
    }
    return try isNoiseNamed(element)
}

private func isNoiseNamed(_ element: Element) throws -> Bool {
    try !nameTokens(element).isDisjoint(with: noiseNames)
}

// MARK: The article

/// How much of an element's text is outside links.
private func proseLength(_ element: Element) throws -> Int {
    try element.text().count - linkLength(element)
}

private func linkLength(_ element: Element) throws -> Int {
    try element.select("a").array().reduce(0) { try $0 + $1.text().count }
}

private func longest(_ elements: [Element]) throws -> (element: Element, length: Int)? {
    try elements.map { (element: $0, length: try proseLength($0)) }.max { $0.length < $1.length }
}

/// The `article` with the most text, or `main` where that holds more than twice as much, as it
/// does around a list of teasers. Either must hold a good part of the page's text, or it is only
/// a card beside a story set in plain blocks, and the block that scores best is taken.
private func mainContent(_ body: Element) throws -> Element {
    let pageLength = try proseLength(body)
    func isEnough(_ length: Int) -> Bool {
        length >= minArticleLength && Double(length) >= Double(pageLength) * minShare
    }
    let articles = try body.select("article").array().filter { try !isNoiseNamed($0) }
    let article = try longest(articles)
    let main = try longest(body.select(mainSelector).array())
    if let article, isEnough(article.length) {
        if let main, main.length > article.length * 2 { return main.element }
        return article.element
    }
    if let main, isEnough(main.length) { return main.element }
    return try bestBlock(body)
}

/// Takes out the teasers and the like that are set as articles among the text.
private func removeCards(in container: Element) throws {
    let length = try proseLength(container)
    for article in try container.select("article").array() where article !== container {
        // One with most of the text is the story, whatever it is called.
        if try isNoiseNamed(article) && proseLength(article) * 2 < length {
            try article.remove()
        }
    }
}

/// Scores blocks by the paragraphs in them: longer ones and those with more punctuation count
/// for more, and links count against. An `article` is complete in itself, so what is in one
/// counts for nothing around it.
private func bestBlock(_ body: Element) throws -> Element {
    let blockTags: Set<String> = ["article", "body", "div", "main", "section"]
    /// From the paragraphs close inside each block.
    var scores: [ObjectIdentifier: (element: Element, score: Double)] = [:]
    var order: [ObjectIdentifier] = []
    /// From all the paragraphs anywhere inside each element.
    var totals: [ObjectIdentifier: Double] = [:]

    for paragraph in try body.select("p, pre") {
        let text = try paragraph.text()
        if text.count < 25 { continue }
        let marks = text.count { ",.!?;、。，".contains($0) }
        let points = 1 + Double(marks) + min(Double(text.count) / 100, 3)
        let outsideLinks = try points * Double(max(0, proseLength(paragraph))) / Double(text.count)
        var share = 1.0
        var next = paragraph.parent()
        while let element = next {
            let id = ObjectIdentifier(element)
            totals[id, default: 0] += outsideLinks
            if share >= 0.5, blockTags.contains(element.tagName()) {
                if scores[id] == nil { order.append(id) }
                scores[id, default: (element, 0)].score += points * share
                share /= 2
            }
            if element === body || element.tagName() == "article" { break }
            next = element.parent()
        }
    }

    var best: (element: Element, score: Double)?
    for (element, score) in order.compactMap({ scores[$0] }) {
        let length = try element.text().count
        let density = length > 0 ? Double(try linkLength(element)) / Double(length) : 0
        let named = try !nameTokens(element)
            .isDisjoint(with: ["article", "content", "entry", "post", "story", "text"])
        let final = score * max(0, 1 - density) * (named ? 1.25 : 1)
        if final > best?.score ?? 0 { best = (element, final) }
    }
    guard let best, best.score >= minScore else { return body }

    // Text split among neighbouring blocks: go out as far as a neighbour holds a good part.
    let own = totals[ObjectIdentifier(best.element)] ?? 0
    var chosen = best.element
    var inner = best.element
    while inner !== body && inner.tagName() != "article", let outer = inner.parent() {
        let beside =
            (totals[ObjectIdentifier(outer)] ?? 0) - (totals[ObjectIdentifier(inner)] ?? 0)
        if beside >= own / 4 { chosen = outer }
        inner = outer
    }
    return chosen
}
