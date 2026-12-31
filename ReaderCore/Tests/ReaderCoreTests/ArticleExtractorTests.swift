import Foundation
import Testing

@testable import ReaderCore

/// Long enough to be taken for an article, with the punctuation of one.
private let sentence = "The quick brown fox jumps over the lazy dog, and then, tired, it sleeps. "
private let long = String(repeating: sentence, count: 4).trimmingCharacters(in: .whitespaces)

private func page(_ body: String, head: String = "<title>A Page</title>") -> String {
    "<!DOCTYPE html><html><head>\(head)</head><body>\(body)</body></html>"
}

private func extract(_ html: String, at address: String = "https://example.com/posts/one.html") throws -> (
    title: String, texts: [String], headings: [ArticleHeading]
) {
    let article = try extractArticle(html: html, url: URL(string: address)!)
    return (article.title, article.paragraphs.map(\.text), article.headings)
}

struct ArticleExtractorTests {
    @Test func anArticleIsReadWithoutWhatSurroundsIt() throws {
        let html = page(
            """
            <header><p>Site banner</p></header>
            <nav><a href="/">Home</a></nav>
            <div class="breadcrumbs">Home &gt; Posts</div>
            <article>
              <header><p>By a writer</p></header>
              <p>\(long)</p>
              <div class="post-share">Share this</div>
              <div id="relatedPosts">More to read</div>
              <div role="complementary">An aside by role</div>
              <p aria-hidden="true">Decoration</p>
              <form><input value="x"><button>Send</button> Sign up</form>
              <div class="shared-layout unrelated"><p>Still here.</p></div>
              <footer>Filed under foxes</footer>
            </article>
            <aside>Sidebar text</aside>
            <div id="comments"><article class="comment"><p>\(long) \(long)</p></article></div>
            <footer>Copyright</footer>
            """)
        let texts = try extract(html).texts
        #expect(texts == ["By a writer", long, "Still here."])
    }

    @Test(arguments: [
        #"<meta property="og:title" content="From Open Graph"><title>No</title>"#,
        #"<meta name="twitter:title" content="From Open Graph"><title>No</title>"#,
    ])
    func theTitleIsTakenFromTheMetaElementsFirst(head: String) throws {
        let html = page("<article><h1>Heading</h1><p>\(long)</p></article>", head: head)
        #expect(try extract(html).title == "From Open Graph")
    }

    @Test func theArticlesHeadingIsTheTitleAheadOfTheTitleElement() throws {
        let html = page("<article><h1>The  Heading</h1><p>\(long)</p></article>")
        let article = try extract(html)
        #expect(article.title == "The Heading")
        // Not said twice.
        #expect(article.texts == [long])
        #expect(article.headings.isEmpty)
    }

    @Test(arguments: [
        ("Title | Site", "Title"), ("Foo - Bar - Site", "Foo - Bar"), ("Title — Site", "Title"),
        ("A well-known e-mail", "A well-known e-mail"), ("| Site", "| Site"),
    ])
    func theSiteNameIsDroppedFromTheTitleElement(written: String, title: String) throws {
        let html = page("<p>\(long)</p>", head: "<title>\(written)</title>")
        #expect(try extract(html).title == title)
    }

    @Test func aPageWithoutATitleIsNamedByItsAddress() throws {
        #expect(try extract(page("<p>\(long)</p>", head: "")).title == "example.com/one")
        #expect(
            try extract(page("<p>\(long)</p>", head: ""), at: "https://example.com/").title == "example.com")
    }

    @Test func withoutAnArticleElementTheBlockWithTheTextIsChosen() throws {
        let links = (1...20).map { "<p><a href=\"/\($0)\">A linked headline, number \($0).</a></p>" }
        let html = page(
            """
            <div class="menu-list">\(links.joined())</div>
            <div class="content"><p>\(long)</p><p>\(sentence)</p></div>
            <div><p>A short note at the end of the page.</p></div>
            """)
        #expect(try extract(html).texts == [long, sentence.trimmingCharacters(in: .whitespaces)])
    }

    @Test func textSplitAmongNeighbouringBlocksIsKeptTogether() throws {
        let html = page(
            """
            <div><div><div><p>\(long)</p></div></div><div><div><p>\(long) End.</p></div></div></div>
            <div><p>\(String(repeating: "<a href=a>link</a> ", count: 30))</p></div>
            """)
        #expect(try extract(html).texts == [long, long + " End."])
    }

    @Test func textSetStraightInTheBodyIsKept() throws {
        let html = page("<p>\(long)</p><p>\(long)</p><div><p>A short note at the end of it all.</p></div>")
        #expect(try extract(html).texts.count == 3)
    }

    @Test func ofSeveralArticlesTheOneWithTheMostTextIsRead() throws {
        let shorter = "<article><p>\(sentence)\(sentence)\(sentence)</p></article>"
        let html = page(shorter + "<article><p>\(long)</p></article>")
        #expect(try extract(html).texts == [long])
    }

    @Test func aListOfTeasersIsReadWhole() throws {
        let teaser = "<article><p>\(long)</p></article>"
        let html = page("<main>\(String(repeating: teaser, count: 3))</main>")
        #expect(try extract(html).texts == [long, long, long])
    }

    @Test(arguments: [
        "", #" class="related""#, #" class="promo card""#, #" id="sidebarTeaser""#,
    ])
    func teaserCardsBesideAStoryInABlockAreNotReadInItsPlace(name: String) throws {
        let card = "<article\(name)><p>\(long)</p></article>"
        let story = [long + " One.", long + " Two.", long + " Three."]
        let block = "<div>\(story.map { "<p>\($0)</p>" }.joined())</div>"
        for cards in [card, String(repeating: card, count: 6)] {
            #expect(try extract(page(block + cards)).texts == story)
            #expect(try extract(page(block + "<div>\(cards)</div>")).texts == story)
        }
    }

    @Test func aStoryOfOneParagraphIsNotOutscoredByTheCardsTogether() throws {
        let card = "<article><p>\(long)</p></article>"
        let story = "\(long) \(long)"
        let html = page("<div><p>\(story)</p></div><div>\(String(repeating: card, count: 8))</div>")
        #expect(try extract(html).texts == [story])
    }

    @Test(arguments: [#"id="comments""#, #"class="comments""#, #"class="post-comments""#])
    func aShortArticleWithLongCommentsIsStillChosen(name: String) throws {
        let comment = "<article class=\"comment\"><p>\(long) \(long)</p></article>"
        let html = page(
            "<article><p>\(long)</p></article><div \(name)>\(String(repeating: comment, count: 5))</div>")
        #expect(try extract(html).texts == [long])
    }

    @Test(
        arguments: [
            "comments-section", "post-comments", "disqus_thread", "discussion", "responses",
        ], [#"<article>"#, #"<article class="post tag-social">"#])
    func aShortStoryIsNotReplacedByTheRepliesToIt(name: String, opening: String) throws {
        let reply = "<div><p>\(long) \(long)</p></div>"
        let thread = "<div class=\"\(name)\">\(String(repeating: reply, count: 6))</div>"
        let story = "\(opening)<h1>A Page</h1><p>\(long)</p></article>"
        #expect(try extract(page(story + thread)).texts == [long])
        #expect(try extract(page("<main>\(story + thread)</main>")).texts == [long])
    }

    @Test(arguments: ["comments-section", "post-comments", "disqus_thread"])
    func aCommentThreadIsStrippedHoweverLongItIs(name: String) throws {
        let reply = "<div><p>\(long) \(long)</p></div>"
        let thread = "<div id=\"\(name)\">\(String(repeating: reply, count: 6))</div>"
        let html = page("<div><p>\(long)</p></div>" + thread)
        #expect(try extract(html).texts == [long])
    }

    @Test(arguments: ["<main><p>\(long)</p></main>", "<h1>A Page</h1><p>\(long)</p>"])
    func aWrapperNamedForCommentsThatHoldsTheStoryIsKept(story: String) throws {
        let texts = try extract(page("<div class=\"has-comments\">\(story)</div>")).texts
        #expect(texts == [long])
    }

    @Test(arguments: [0, 1])
    func aListOfEntriesWithoutAMainElementIsReadTogether(wrapped: Int) throws {
        let entries = (1...8).map { "<article><h2>Entry \($0)</h2><p>\(long)</p></article>" }.joined()
        let list = wrapped == 1 ? "<div>\(entries)</div>" : entries
        let texts = try extract(page("<h1>Live</h1><div><p>As it happens.</p></div>" + list)).texts
        #expect(texts.filter { $0 == long }.count == 8)
        #expect(texts.contains("Entry 8"))
    }

    @Test(arguments: [
        "has-comments", "no-comments", "with-comments", "without-comments", "comments-open",
        "comments-closed", "post comments_enabled", "commentsDisabled",
    ])
    func aWrapperThatOnlyFlagsCommentsIsNotStripped(name: String) throws {
        let html = page("<h1>A Page</h1><div class=\"\(name)\"><article><p>\(long)</p></article></div>")
        #expect(try extract(html).texts == [long])
    }

    @Test func aShortStoryInMainIsNotReplacedByCardsOutsideIt() throws {
        let cards = String(repeating: "<article><p>\(long) More.</p></article>", count: 8)
        let html = page("<h1>A Page</h1><main><p>\(long)</p></main><div>\(cards)</div>")
        #expect(try extract(html).texts == [long])
    }

    @Test func aMainWithTheTitleIsReadOverALongerCardOutsideIt() throws {
        let card = "<article><p>\(long) \(long)</p></article>"
        let html = page("<main><h1>A Page</h1><p>\(long)</p></main>" + card)
        #expect(try extract(html).texts == [long])
    }

    @Test(arguments: ["form", "div class=\"has-sidebar\"", "div aria-hidden=\"true\""])
    func aWrapperAroundTheWholePageIsNotStripped(tag: String) throws {
        let name = tag.prefix { $0 != " " }
        let html = page("<\(tag)><div><p>\(long)</p></div></\(name)>")
        #expect(try extract(html).texts == [long])
    }

    @Test func aHeadingOrCodeNamedLikeNoiseIsKept() throws {
        let html = page(
            """
            <article><p>\(long)</p><h2 id="social-media">Social media</h2>
            <pre><span class="token comment">// why</span></pre></article>
            """)
        #expect(try extract(html).texts == [long, "Social media", "// why"])
    }

    @Test(arguments: [
        "", "<div id=\"root\"></div><script>start()</script>",
        "<noscript>You need to enable JavaScript to run this app.</noscript><div id=\"root\"></div>",
        "<article><h1>A Page</h1></article>",
    ])
    func aPageWithNothingToReadSaysSo(body: String) {
        #expect(throws: ImportError.noReadableText) { try extract(page(body)) }
    }

    @Test(arguments: [
        #"<section id="cookies"><h2>Cookies</h2><p>Kept.</p></section>"#,
        #"<section id="related-work"><h2>Earlier studies</h2><p>Kept.</p></section>"#,
        #"<div class="section" id="comments"><h2>Comments</h2><p>Kept.</p></div>"#,
        ##"<div id="related-work"><h2>2.1 Related work<a href="#related-work">¶</a></h2><p>Kept.</p></div>"##,
        #"<div id="sharing"><h3>Sharing</h3><p>Kept.</p></div>"#,
    ])
    func aSectionNamedByItsHeadingIsKept(section: String) throws {
        let texts = try extract(page("<article><p>\(long)</p>\(section)</article>")).texts
        #expect(texts.count == 3)
        #expect(texts.last == "Kept.")
    }

    @Test(arguments: [
        #"<div id="comments"><h3>Comments</h3><p>Reply.</p></div>"#,
        #"<div id="sidebar"><h3>More from us</h3><p>Reply.</p></div>"#,
        #"<section class="related" id="x"><h3>x</h3><p>Reply.</p></section>"#,
    ])
    func aBlockNamedAsNoiseIsStillStripped(block: String) throws {
        #expect(try extract(page("<article><p>\(long)</p>\(block)</article>")).texts == [long])
    }

    private func links(_ names: [String]) -> String {
        "<ul>" + names.map { "<li><a href=\"/x\">\($0)</a></li>" }.joined() + "</ul>"
    }

    @Test func listsOfNothingButLinksAreLeftOut() throws {
        let languages = links(
            Array(repeating: ["Afrikaans", "Deutsch", "Español", "Français"], count: 3).flatMap { $0 })
        let html = page(
            """
            <main><h1>A Page</h1><div><span>4 languages</span>\(languages)</div><p>\(long)</p>
            <div id="catlinks"><a href="/c">Categories</a>: \(links(["Towers", "Lights", "Coasts"]))</div></main>
            """)
        #expect(try extract(html).texts == [long])
    }

    @Test func linksWithDescriptionsAndAFewLinksStay() throws {
        let described = (1...3).map {
            "<li><a href=\"/\($0)\">Part \($0)</a>, which tells of its own matter</li>"
        }
        let html = page(
            "<article><p>\(long)</p><ul>\(described.joined())</ul>\(links(["One", "Two"]))</article>")
        #expect(try extract(html).texts.count == 6)
    }

    @Test func wikipediasEditLinksAreDropped() throws {
        let edit = ##"<span class="mw-editsection">[<a href="#e">edit</a>]</span>"##
        let html = page("<article><p>\(long)</p><div><h2>One</h2>\(edit)</div><p>Text.</p></article>")
        #expect(try extract(html).texts == [long, "One", "Text."])
    }

    @Test(arguments: ["div", "p"])
    func aSentenceMadeMostlyOfLinksStays(tag: String) throws {
        let sentence =
            #"<a href="/1">One thing</a>, <a href="/2">another thing</a> and "#
            + #"<a href="/3">a third thing</a>."#
        let html = page("<article><p>\(long)</p><\(tag)>\(sentence)</\(tag)></article>")
        #expect(try extract(html).texts == [long, "One thing, another thing and a third thing."])
    }

    @Test(arguments: [
        "", "<table><tr><td>1984</td></tr></table>", "<p>Choose a guide. Each one is short.</p>",
    ])
    func linksStayWhereLittleElseWouldBeRead(beside: String) throws {
        let html = page("<main>\(beside)\(links(["Install", "Use", "Remove"]))</main>")
        #expect(try extract(html).texts.suffix(3) == ["Install", "Use", "Remove"])
    }

    @Test(arguments: ["", "<h1>A Page</h1>"])
    func aMenuOutsideALayoutTableDoesNotStandForThePage(heading: String) throws {
        let table = "<table><tr><td><p>\(long)</p><p>\(long)</p></td></tr></table>"
        let html = page(heading + links(["Home", "About", "Contact"]) + table)
        #expect(try extract(html).texts == [long, long])
    }

    @Test(arguments: ["?", "!", "."])
    func aMenuWhoseLastLinkEndsAsASentenceDoesIsDropped(mark: String) throws {
        let menu =
            #"<div><a href="/">Home</a> <a href="/a">About</a> <a href="/h">Need help\#(mark)</a></div>"#
        #expect(try extract(page("<article>\(menu)<p>\(long)</p></article>")).texts == [long])
    }

    @Test func aPageOfContentsKeepsItsLinks() throws {
        let html = page("<main><h1>A Page</h1><h2>Guides</h2>\(links(["Install", "Use", "Remove"]))</main>")
        #expect(try extract(html).texts == ["Guides", "Install", "Use", "Remove"])
    }

    @Test func aPageLaidOutWithTablesIsRead() throws {
        let html = page(
            "<table><tr><td><img src=\"nav.gif\"></td><td>\(long)<br><br>\(long)</td></tr></table>")
        #expect(try extract(html).texts.filter { $0 == long }.count == 2)
    }

    @Test func aDataTableBesideTextIsStillLeftOut() throws {
        let html = page("<article><p>\(long)</p><table><tr><td>1984</td></tr></table></article>")
        #expect(try extract(html).texts == [long])
    }

    @Test(arguments: [
        ("A Page - Wikipedia", "A Page"), ("A Page - HTTP | MDN", "A Page"), ("a page :: Docs", "A Page"),
        ("A Page: a study", "A Page: a study"), ("A Page-turner", "A Page-turner"),
    ])
    func theHeadingStandsForATitleThatOnlyAddsToIt(written: String, title: String) throws {
        let html = page(
            "<article><h1>A Page</h1><p>\(long)</p></article>",
            head: "<meta property=\"og:title\" content=\"\(written)\">")
        #expect(try extract(html).title == title)
    }

    @Test(arguments: ["¶", "#", "§"])
    func aHeadingsPermalinkIsDropped(mark: String) throws {
        let html = page(
            "<article><p>\(long)</p><h2>One <a href=\"/one\">\(mark)</a></h2><p>Text.</p></article>")
        #expect(try extract(html).texts == [long, "One", "Text."])
    }

    @Test(arguments: [
        ("https://a.com/pdf/1512.03385", "a.com/1512.03385"), ("https://a.com/notes.HTML", "a.com/notes"),
    ])
    func onlyAKnownExtensionIsDroppedFromANameTakenFromTheAddress(address: String, title: String) throws {
        #expect(try extract(page("<p>\(long)</p>", head: ""), at: address).title == title)
    }

    @Test func aDeeplyNestedPageIsReadOnASmallStack() async throws {
        let html = page(String(repeating: "<div>", count: 500) + "<p>\(long)</p>")
        let url = URL(string: "https://example.com/")!
        let resource = FetchedResource(
            data: Data(html.utf8), finalURL: url, mimeType: "text/html", textEncodingName: nil)
        let book = try await Task.detached { try importFetchedResource(resource, sourceURL: url) }.value
        #expect(book.chapters.flatMap(\.paragraphs).map(\.text) == [long])
    }

    /// SwiftSoup's own limit, which also keeps the walk over the page from overflowing the stack.
    @Test func aPageNestedDeeperThanABrowserAllowsIsRefused() {
        let html = page(String(repeating: "<div>", count: 2000) + long)
        let url = URL(string: "https://example.com/")!
        let resource = FetchedResource(
            data: Data(html.utf8), finalURL: url, mimeType: "text/html", textEncodingName: nil)
        #expect(throws: ImportError.damaged) { try importFetchedResource(resource, sourceURL: url) }
    }
}

struct ArticleContentsTests {
    private func contents(_ body: String, head: String = "<title>Title</title>") throws -> (
        chapters: [Chapter], toc: [TOCEntry]
    ) {
        let article = try extractArticle(
            html: page("<article>\(body)</article>", head: head),
            url: URL(string: "https://example.com/")!)
        return articleContents(
            title: article.title, paragraphs: article.paragraphs, headings: article.headings)
    }

    private func listed(_ toc: [TOCEntry]) -> [String] {
        toc.map { "\($0.depth) \($0.title) \($0.position.chapter).\($0.position.paragraph)" }
    }

    @Test func topHeadingsStartChaptersAndThoseBelowAreNested() throws {
        let book = try contents(
            """
            <p>\(long)</p><h2>One</h2><p>Text.</p><h3>Inner</h3><h4>Deeper</h4><p>Text.</p>
            <h2>Two</h2><p>Text.</p>
            """)
        #expect(book.chapters.map(\.title) == ["Title", "One", "Two"])
        #expect(book.chapters.map(\.paragraphs.count) == [1, 5, 2])
        #expect(
            listed(book.toc) == [
                "0 Title 0.0", "0 One 1.0", "1 Inner 1.2", "2 Deeper 1.3", "0 Two 2.0",
            ])
    }

    @Test func aLoneSectionHeadingLeavesOneChapter() throws {
        let book = try contents("<p>\(long)</p><h2>Only</h2><p>Text.</p><h3>Under</h3><p>Text.</p>")
        #expect(book.chapters.map(\.title) == ["Title"])
        #expect(listed(book.toc) == ["0 Only 0.1", "1 Under 0.3"])
    }

    @Test func aHeadingThatOpensTheTextAboveTheRestIsNotASection() throws {
        let book = try contents(
            "<h1>Another name</h1><p>\(long)</p><h2>One</h2><h2>Two</h2><p>Text.</p>",
            head: #"<meta property="og:title" content="Title">"#)
        #expect(book.chapters.map(\.title) == ["Title", "One", "Two"])
        #expect(listed(book.toc) == ["0 Another name 0.0", "1 One 1.0", "1 Two 2.0"])
    }

    @Test func aHeadingSetInSeveralParagraphsIsListedOnce() throws {
        let book = try contents(
            """
            <p>\(long)</p><h2><div>1</div><div>First</div></h2><p>Text.</p>
            <h2>2<br><br>Second</h2><p>Text.</p>
            """)
        #expect(listed(book.toc) == ["0 Title 0.0", "0 1 First 1.0", "0 2 Second 2.0"])
    }

    @Test func anArticleWithoutHeadingsListsItsTitle() throws {
        let book = try contents("<p>\(long)</p>")
        #expect(book.chapters.map(\.title) == ["Title"])
        #expect(listed(book.toc) == ["0 Title 0.0"])
    }
}
