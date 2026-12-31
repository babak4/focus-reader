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
/// The fewest letters that are more than a sentence or two, and so worth reading without the
/// lists of links or the tables beside them.
private let minProseLetters = 200

private typealias Article = (title: String, paragraphs: [Paragraph], headings: [ArticleHeading])

/// One way of reading a page: the article, nil if there are no words, and how much of it and of
/// the page's tables is text outside links, in letters and digits.
private typealias Reading = (article: Article?, prose: Int, tabled: Int)

/// Returns a page's title, the article's paragraphs and its headings. `url` names a page that
/// has no title. Throws `ImportError.noReadableText` if there are no words, and whatever
/// `checkCancelled`, called between the stages, throws.
func extractArticle(
    html: String, url: URL, checkCancelled: () throws -> Void = {}
) throws -> (title: String, paragraphs: [Paragraph], headings: [ArticleHeading]) {
    let plain = try readPage(html, url, tablesAsBlocks: false, checkCancelled: checkCancelled)
    // Old pages are laid out with tables, which are otherwise left out as data.
    if plain.article == nil || plain.prose < minProseLetters && plain.tabled >= minProseLetters {
        let laidOut = try readPage(html, url, tablesAsBlocks: true, checkCancelled: checkCancelled)
        if let article = laidOut.article, plain.article == nil || laidOut.prose > plain.prose {
            return article
        }
    }
    guard let article = plain.article else { throw ImportError.noReadableText }
    return article
}

private func readPage(
    _ html: String, _ url: URL, tablesAsBlocks: Bool, checkCancelled: () throws -> Void
) throws -> Reading {
    try checkCancelled()
    let document = try SwiftSoup.parse(html)
    try checkCancelled()
    if tablesAsBlocks {
        for element in try document.select("table, tbody, thead, tfoot, tr, td, th") {
            try element.tagName("div")
        }
    }
    try removeHeadingLinks(document)
    // The title is often in what is about to be stripped.
    let heading = try document.select("h1").first()
    let title = try pageTitle(document).map { try withoutSuffix($0, after: heading) } ?? addressTitle(url)
    guard let body = document.body() else { throw ImportError.noReadableText }
    func holdsTitle(_ element: Element) throws -> Bool {
        try element.select(headingSelector).contains {
            try $0 === heading || comparable($0.text()) == comparable(title)
        }
    }
    try strip(body, heading: heading, holdsTitle: holdsTitle)
    let tabled = try body.select("table").array()
        .filter { table in !isInside(table) { $0.tagName() == "table" } }
        .reduce(0) { sum, table in
            let inTable = tally(table, skipping: skippedTags.subtracting(["table"]))
            return sum + inTable.letters - inTable.linked
        }
    try checkCancelled()
    let container = try mainContent(body, holdsTitle: holdsTitle)
    try removeCards(in: container, holdsTitle: holdsTitle)
    try removeLinkBlocks(in: container, holdsTitle: holdsTitle)
    try checkCancelled()
    var tallies: [ObjectIdentifier: Tally] = [:]
    let all = tally(container, skipping: skippedTags) { tallies[ObjectIdentifier($0)] = $1 }
    let prose = try container.select(headingSelector).reduce(all.letters - all.linked) { left, heading in
        let inHeading = tallies[ObjectIdentifier(heading)] ?? Tally()
        return left - (inHeading.letters - inHeading.linked)
    }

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
    guard paragraphs.contains(where: { !$0.words.isEmpty }) else { return (nil, 0, tabled) }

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
    return ((title, paragraphs, headings), prose, tabled)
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

/// The page's own heading, where the title is it followed by the site's name, or by more than one.
private func withoutSuffix(_ title: String, after heading: Element?) throws -> String {
    let name = collapsed(try heading?.text() ?? "")
    guard !name.isEmpty, let found = title.range(of: name, options: [.anchored, .caseInsensitive]),
        title[found.upperBound...].prefixMatch(of: #/ (-|\||—|–|·|::) /#) != nil
    else { return title }
    return name
}

/// Takes out what sites set by their headings for their own use: the "¶" or "#" that links to
/// one, and Wikipedia's "[edit]".
private func removeHeadingLinks(_ document: Document) throws {
    for link in try document.select(".mw-editsection") {
        try link.remove()
    }
    for link in try document.select("h1 a, h2 a, h3 a, h4 a, h5 a, h6 a")
    where ["¶", "#", "§"].contains(collapsed(try link.text())) {
        try link.remove()
    }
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
    let name = fileName(of: url)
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
    "cookie", "cookies", "disqus", "newsletter", "promo", "related", "share", "sharing", "sidebar", "social",
    "subscribe",
]
/// Names of a comment thread, which can well be longer than what it is about.
private let commentNames: Set<String> = ["comment", "comments", "disqus"]
/// Words that make a comment name in the same class a flag.
private let flagWords: Set<String> = [
    "closed", "disabled", "enabled", "has", "no", "open", "with", "without",
]
private let headingSelector = "h1, h2, h3, h4, h5, h6"
private let mainSelector = "main, [role=main]"

/// The words of an element's classes and id: `relatedPosts` and `post-share` hold "related" and
/// "share", while "unrelated" and "shared" are words of their own.
private func nameTokens(_ element: Element, includingID: Bool = true) throws -> Set<String> {
    var names = try element.className().split(whereSeparator: \.isWhitespace).map(String.init)
    if includingID { names.append(element.id()) }
    return names.reduce(into: []) { tokens, name in
        let spaced = name.replacing(/([a-z0-9])([A-Z])/) { "\($0.1) \($0.2)" }
        let words = spaced.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        // "tag-social" says what a post is about, not what the element is.
        if words.first == "tag" || words.first == "category" { return }
        // "has-comments" says something of the page, not that this is the thread.
        let isFlag = !flagWords.isDisjoint(with: words)
        tokens.formUnion(isFlag ? words.filter { !commentNames.contains($0) } : words)
    }
}

/// The names that can mark an element as noise. The id of a section of an article is made from its
/// heading, as in `<section id="cookies">`, so there it says what the text is about instead.
private func noiseTokens(_ element: Element) throws -> Set<String> {
    let tokens = try nameTokens(element)
    if tokens.isDisjoint(with: noiseNames) || element.id().isEmpty { return tokens }
    let classTokens = try nameTokens(element, includingID: false)
    if element.tagName() == "section" || element.hasClass("section") { return classTokens }
    // A comment thread is commonly headed by its own name.
    if !tokens.subtracting(classTokens).isDisjoint(with: commentNames) { return tokens }
    guard let heading = try element.select(headingSelector).first() else { return tokens }
    // Without the section number that a heading may have and the id lacks.
    func letters(_ text: String) -> Substring {
        text.lowercased().filter { $0.isLetter || $0.isNumber }[...].drop(while: \.isNumber)
    }
    return try letters(heading.text()) == letters(element.id()) ? classTokens : tokens
}

private func isInside(_ element: Element, _ test: (Element) throws -> Bool) rethrows -> Bool {
    var next = element.parent()
    while let parent = next {
        if try test(parent) { return true }
        next = parent.parent()
    }
    return false
}

/// Whether an element holds the page's first `h1`, or a heading that says its title.
private typealias TitleTest = (Element) throws -> Bool

private func strip(_ body: Element, heading: Element?, holdsTitle: TitleTest) throws {
    let pageLength = try body.text().count

    // What holds the article stays, whatever it is called. An article among the comments or the
    // related links is not it.
    let articles = try body.select("article").array().filter { article in
        try !isNoiseNamed(article)
            && !isInside(article) { outer in
                try outer !== body && outer.tagName() != "html"
                    && (["aside", "footer", "nav"].contains(outer.tagName())
                        || !noiseTokens(outer).isDisjoint(with: commentNames.union(["related"])))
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

    /// What has been removed, and all that was in it, which need no look of their own.
    var removed: Set<ObjectIdentifier> = []
    for element in try body.getAllElements().array() where element !== body {
        if let parent = element.parent(), removed.contains(ObjectIdentifier(parent)) {
            removed.insert(ObjectIdentifier(element))
            continue
        }
        guard try isNoise(element) else { continue }
        let tag = element.tagName()
        // A comment thread is kept only for what it holds, never for how long it is.
        let isThread = try tag != "article" && !noiseTokens(element).isDisjoint(with: commentNames)
        var isKept = holders.contains(ObjectIdentifier(element))
        if !isKept && isThread {
            isKept = heading.map { isInside($0) { $0 === element } } ?? false
        } else if !isKept {
            isKept =
                try (tag == "article" && !element.hasClass("comment"))
                || (!controlTags.contains(tag) && element.text().count * 2 > pageLength)
        }
        if !isKept {
            removed.insert(ObjectIdentifier(element))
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
    // The name is looked at first, as the way up the page is long.
    return try isNoiseNamed(element) && !element.iS(headingSelector)
        && !isInside(element) { ["code", "pre"].contains($0.tagName()) }
}

private func isNoiseNamed(_ element: Element) throws -> Bool {
    try !noiseTokens(element).isDisjoint(with: noiseNames)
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

/// A `main` with enough text holds the article, whatever lies outside it: its one article with
/// the title or most of its text, else all of it. Without one, the one `article` with the title,
/// then the longest if it holds a good part of the page, and failing that the entries of a list
/// or the block that scores best, which may be the body.
private func mainContent(_ body: Element, holdsTitle: TitleTest) throws -> Element {
    let all = try body.select("article").array()
    let articles = try all.filter { try !isNoiseNamed($0) }
    // Where several articles have a top heading, they are a list and none of them is the story.
    let isList = try all.filter { try !$0.select("h1").isEmpty() }.count > 1
    func titled(_ candidates: [Element]) throws -> Element? {
        if isList { return nil }
        let found = try candidates.filter { try holdsTitle($0) && proseLength($0) >= minArticleLength }
        return found.count == 1 ? found[0] : nil
    }

    if let main = try longest(body.select(mainSelector).array()), main.length >= minArticleLength {
        let inside = articles.filter { article in isInside(article) { $0 === main.element } }
        if let story = try titled(inside) { return story }
        if let article = try longest(inside), article.length * 2 > main.length { return article.element }
        return main.element
    }
    if let story = try titled(articles) { return story }
    if let article = try longest(articles), article.length >= minArticleLength,
        try Double(article.length) >= Double(proseLength(body)) * minShare
    {
        return article.element
    }
    return try entryList(body, articles) ?? bestBlock(body)
}

/// The element around several articles, where they are all the page has to say, as in a live
/// blog: nil if a block outside them holds a story of its own.
private func entryList(_ body: Element, _ articles: [Element]) throws -> Element? {
    let entries = try articles.filter { article in
        try !isInside(article) { $0.tagName() == "article" } && proseLength(article) > 0
    }
    guard entries.count > 1 else { return nil }

    for block in try [body] + body.select("div, section").array() {
        if block.tagName() == "article" || isInside(block, { $0.tagName() == "article" }) { continue }
        // Around articles, only the block's own paragraphs are outside them.
        let outside =
            try block.select("article").isEmpty()
            ? proseLength(block)
            : block.children().array().filter { ["p", "pre"].contains($0.tagName()) }
                .reduce(0) { try $0 + proseLength($1) }
        if outside >= minArticleLength { return nil }
    }

    var shared = entries[0].parent()
    while let element = shared, element !== body,
        !entries.allSatisfy({ entry in isInside(entry) { $0 === element } })
    {
        shared = element.parent()
    }
    return shared
}

/// Takes out the teasers and the like that are set as articles among the text.
private func removeCards(in container: Element, holdsTitle: TitleTest) throws {
    let length = try proseLength(container)
    for article in try container.select("article").array() where article !== container {
        // One with the title, or with most of the text, is the story, whatever it is called.
        if try isNoiseNamed(article) && !holdsTitle(article) && proseLength(article) * 2 < length {
            try article.remove()
        }
    }
}

/// How much text an element holds, in letters and digits, and how much of it is in links.
private struct Tally {
    var letters = 0
    var linked = 0
    var links = 0

    static func += (sum: inout Tally, other: Tally) {
        sum.letters += other.letters
        sum.linked += other.linked
        sum.links += other.links
    }
}

/// Counts an element from the bottom up, telling `visit` of each in it, as asking each block for
/// its text is slow on a deep page. What is in a `skipped` element, which is not read out, counts
/// for nothing.
@discardableResult private func tally(
    _ node: Node, skipping skipped: Set<String>, visit: (Element, Tally) -> Void = { _, _ in }
) -> Tally {
    var sum = Tally()
    if let text = node as? TextNode {
        sum.letters = text.getWholeText().count { $0.isLetter || $0.isNumber }
    } else if let element = node as? Element, !skipped.contains(element.tagName()) {
        for child in element.getChildNodes() { sum += tally(child, skipping: skipped, visit: visit) }
        if element.tagName() == "a" {
            sum.linked = sum.letters
            sum.links += 1
        }
        visit(element, sum)
    }
    return sum
}

/// Takes out the menus, language lists, category boxes and the like that are set among the text:
/// lists and blocks of several links with next to nothing else. A sentence made of links stays.
/// Where little but headings would be left, as on a page of contents, the links are what there is
/// to read and stay.
private func removeLinkBlocks(in container: Element, holdsTitle: TitleTest) throws {
    var tallies: [ObjectIdentifier: Tally] = [:]
    let all = tally(container, skipping: skippedTags) { tallies[ObjectIdentifier($0)] = $1 }

    var blocks: [Element] = []
    var found: Set<ObjectIdentifier> = []
    var left = all.letters
    for block in try container.select("div, dl, ol, ul").array() where block !== container {
        let inBlock = tallies[ObjectIdentifier(block)] ?? Tally()
        let unlinked = inBlock.letters - inBlock.linked
        // A sentence has words of its own, where a menu may only end as one does.
        guard inBlock.links >= 3, inBlock.linked > 0, unlinked * 10 <= inBlock.letters,
            !isInside(block, { found.contains(ObjectIdentifier($0)) }), try !holdsTitle(block),
            try unlinked == 0 || !isSentence(block)
        else { continue }
        blocks.append(block)
        found.insert(ObjectIdentifier(block))
        left -= inBlock.letters
    }
    for heading in try container.select(headingSelector)
    where !isInside(heading, { found.contains(ObjectIdentifier($0)) }) {
        left -= tallies[ObjectIdentifier(heading)]?.letters ?? 0
    }
    guard left >= minProseLetters else { return }
    for block in blocks { try block.remove() }
}

/// Whether a block is running text rather than a list: it has no items and ends as a sentence.
private func isSentence(_ block: Element) throws -> Bool {
    guard let last = try collapsed(block.text()).last, ".!?".contains(last) else { return false }
    return try block.select("dd, dt, li").isEmpty()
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
