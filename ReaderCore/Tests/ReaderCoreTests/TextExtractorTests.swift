import Foundation
import SwiftSoup
import Testing

@testable import ReaderCore

struct TextExtractorTests {
    private func paragraphs(_ html: String) throws -> [Paragraph] {
        try extractParagraphs(html: html).paragraphs
    }

    private func texts(_ html: String) throws -> [String] {
        try paragraphs(html).map(\.text)
    }

    private func anchors(_ html: String) throws -> [String: Int] {
        try extractParagraphs(html: html).anchors
    }

    private func emphasised(_ paragraph: Paragraph, _ emphasis: Emphasis) -> [String] {
        paragraph.emphasis
            .filter { $0.1 == emphasis }
            .map { (paragraph.text as NSString).substring(with: $0.0) }
    }

    // MARK: Paragraphs

    @Test func eachBlockBecomesOneParagraph() throws {
        let result = try paragraphs(
            """
            <h1>Title</h1>
            <p>A paragraph.</p>
            <ul><li>First item</li><li>Second item</li></ul>
            <blockquote><p>Quoted.</p></blockquote>
            <div class="poem">
              <div class="stanza"><span>Roses are red,<br/></span><span>violets are blue.<br/></span></div>
              <div class="stanza"><span>Second verse.</span></div>
            </div>
            <h6>Small heading</h6>
            """)
        #expect(
            result.map(\.text) == [
                "Title", "A paragraph.", "First item", "Second item", "Quoted.",
                "Roses are red, violets are blue.", "Second verse.", "Small heading",
            ])
        #expect(
            result.map(\.kind) == [
                .heading, .text, .text, .text, .text, .text, .text, .heading,
            ])
    }

    @Test func blocksInsideAHeadingAreHeadings() throws {
        let result = try paragraphs("<h2><div>Chapter 1</div><div>The River</div></h2><p>Text</p>")
        #expect(result.map(\.kind) == [.heading, .heading, .text])
    }

    @Test func paragraphsCarryWordsAndSentences() throws {
        let paragraph = try #require(try paragraphs("<p>Mr. Smith left. He ran.</p>").first)
        #expect(paragraph.words.count == 5)
        #expect(paragraph.sentences == [0..<3, 3..<5])
    }

    @Test func bareTextIsNeverLost() throws {
        #expect(
            try texts("<div>Before<p>Inside</p>After</div>Loose <span>end</span>")
                == ["Before", "Inside", "After", "Loose end"])
    }

    // MARK: Line breaks

    @Test func twoBreaksSplitAParagraph() throws {
        #expect(try texts("<div>One<br/><br/>Two</div>") == ["One", "Two"])
        #expect(try texts("<div>One<br> \n <br>Two<br><br><br>Three</div>") == ["One", "Two", "Three"])
        #expect(try texts("<p><i>One<br/></i><br/>Two</p>") == ["One", "Two"])
    }

    @Test func oneBreakIsASpace() throws {
        #expect(try texts("<p>One<br/>Two<br/>Three</p>") == ["One Two Three"])
    }

    // MARK: Images

    @Test func anImageBecomesANote() throws {
        let note = try #require(try paragraphs("<img src='a.png' alt='A toad'/>").first)
        #expect(note.kind == .imageNote)
        #expect(note.text == "image skipped")
        #expect(note.words.isEmpty)
        #expect(note.sentences.isEmpty)
    }

    @Test func anImageInsideTextFollowsThatText() throws {
        #expect(
            try texts("<p>Before <img src='a.png'/> after.</p><p>Next</p>")
                == ["Before after.", "image skipped", "Next"])
    }

    @Test func anImageBeforeAnyTextComesFirst() throws {
        let html = "<p id='p'><img src='a.png'/> After.</p><p>Next</p>"
        #expect(try texts(html) == ["image skipped", "After.", "Next"])
        #expect(try anchors(html) == ["p": 0])
    }

    @Test(arguments: [
        "<svg xmlns='http://www.w3.org/2000/svg'><title>Cover</title><image xlink:href='c.jpg'/></svg>",
        "<div><svg viewBox='0 0 1 1'><image width='1' xlink:href='c.jpg'></image></svg></div>",
    ])
    func anSVGWrappedImageBecomesANote(html: String) throws {
        #expect(try texts(html + "<p>Text</p>") == ["image skipped", "Text"])
    }

    @Test func aDrawingWithoutAnImageLeavesNothing() throws {
        #expect(try texts("<p>Text</p><svg><text>label</text></svg>") == ["Text"])
    }

    // MARK: Skipped content

    @Test func headScriptsAndStylesContributeNoText() throws {
        let html = """
            <?xml version="1.0" encoding="utf-8"?>
            <!DOCTYPE html>
            <html xmlns="http://www.w3.org/1999/xhtml">
            <head><title>Book title</title><style>p { color: red }</style><script>var a;</script></head>
            <body><!-- a comment --><script>var b;</script><style>i {}</style><p>Text</p></body>
            </html>
            """
        #expect(try texts(html) == ["Text"])
    }

    @Test(arguments: ["<title/>", "<script src='a.js'/>", "<style/>"])
    func aSelfClosedElementInTheHeadDoesNotSwallowTheText(element: String) throws {
        #expect(try texts("<html><head>\(element)</head><body><p>Text</p></body></html>") == ["Text"])
    }

    @Test func tablesLeaveNoText() throws {
        #expect(
            try texts(
                "<p>Before</p><table><caption>Cap</caption><tr><td>Cell<img src='a'/></td></tr></table><p>After</p>"
            )
                == ["Before", "After"])
    }

    @Test(arguments: [
        "<a epub:type='noteref' href='#n1'>1</a>",
        "<a role='doc-noteref' href='#n1'>1</a>",
        "<sup><a href='#n1'>1</a></sup>",
        "<sup>[<a href='#n1'>1</a>]</sup>",
        "<a href='#n1'><sup>1</sup></a>",
        "<a href='#n1'><sup>*</sup></a>",
    ])
    func footnoteMarkersLeaveNoText(marker: String) throws {
        #expect(try texts("<p>A claim\(marker). More.</p>") == ["A claim. More."])
    }

    @Test(arguments: [
        ("<p>The 4<sup>th</sup> day</p>", "The 4th day"),
        ("<p>See <a href='#a'>the 1<sup>st</sup> part</a>.</p>", "See the 1st part."),
        ("<p>See <a href='#a'>chapter two</a>.</p>", "See chapter two."),
    ])
    func ordinarySuperscriptsAndLinksStay(html: String, text: String) throws {
        #expect(try texts(html) == [text])
    }

    @Test(arguments: [
        "<a class='fnanchor' href='#Footnote_1'>[1]</a>",
        "<a class='pginternal FNanchor' href='#Footnote_A'>[A]</a>",
        "<a class='noteref' href='#n1'>1</a>",
        "<a class='footnote-ref' href='#n1'>a</a>",
        "<a class='footnoteref' href='#n1'>1</a>",
        "<a class='footnote-reference' href='#n1'>1</a>",
        "<sup class='footnote-ref'>1</sup>",
        "<span class='fnanchor'>[1]</span>",
    ])
    func footnoteMarkersKnownByClassLeaveNoText(marker: String) throws {
        #expect(try texts("<p>A claim\(marker). More.</p>") == ["A claim. More."])
    }

    @Test(arguments: [
        "<a href='#n1'>[1]</a>",
        "<a href='#n1'>[123]</a>",
        "<a href='#n1'>[*]</a>",
        "<a href='#n1'>[†]</a>",
        "<a href='#n1'> [ ** ] </a>",
        "<a href='#n1'><span>[</span>2<span>]</span></a>",
    ])
    func aLinkThatIsOnlyABracketedMarkLeavesNoText(marker: String) throws {
        #expect(try texts("<p>A claim\(marker). More.</p>") == ["A claim. More."])
    }

    @Test(arguments: [
        ("<p>It was <a href='#a'>[sic]</a> so.</p>", "It was [sic] so."),
        ("<p>He <a href='#a'>[the Rat]</a> left.</p>", "He [the Rat] left."),
        ("<p>See <a href='#a'>note [1]</a>.</p>", "See note [1]."),
        ("<p>In <a href='#a'>1908</a>.</p>", "In 1908."),
        ("<p>Item [1] and [*] stay.</p>", "Item [1] and [*] stay."),
        ("<p>Item <a id='x'>[1]</a> stays.</p>", "Item [1] stays."),
        ("<p>A <a class='reference' href='#a'>link</a>.</p>", "A link."),
        ("<p class='noteref'>A whole paragraph.</p>", "A whole paragraph."),
    ])
    func bracketedProseAndOrdinaryLinksStay(html: String, text: String) throws {
        #expect(try texts(html) == [text])
    }

    // MARK: A chosen element

    private func extracted(_ selector: String, of html: String) throws -> (
        paragraphs: [Paragraph], anchors: [String: Int], headingLevels: [Int: Int]
    ) {
        let element = try #require(try SwiftSoup.parse(html).select(selector).first())
        return try extractParagraphs(from: element)
    }

    @Test func onlyTheChosenElementIsRead() throws {
        let result = try extracted(
            "article",
            of: "<p>Menu</p><article id='a'><p>One.</p><p id='b'>Two.</p></article><p>Foot</p>")
        #expect(result.paragraphs.map(\.text) == ["One.", "Two."])
        #expect(result.anchors == ["a": 0, "b": 1])
    }

    @Test(arguments: ["p", "h2", "li"])
    func aChosenBlockIsOneParagraph(tag: String) throws {
        let html = "<div>Before<\(tag == "li" ? "ul" : "div")><\(tag)>Chosen <em>one</em>.</\(tag)>"
        let result = try extracted(tag, of: html)
        #expect(result.paragraphs.map(\.text) == ["Chosen one."])
        #expect(result.paragraphs.map(\.kind) == [tag == "h2" ? .heading : .text])
        #expect(result.headingLevels == (tag == "h2" ? [0: 2] : [:]))
    }

    @Test func headingLevelsAreGivenByParagraph() throws {
        let result = try extracted(
            "body",
            of: """
                <h1>A<img src='x'></h1><p>Text.</p><h3>B<br><br>C</h3>
                <h4><span>D</span><div><h6>E</h6></div>F</h4><h2></h2><h5><img src='y'></h5>
                """)
        #expect(
            result.paragraphs.map(\.text)
                == ["A", "image skipped", "Text.", "B", "C", "D", "E", "F", "image skipped"])
        #expect(result.headingLevels == [0: 1, 3: 3, 4: 3, 5: 4, 6: 6, 7: 4])
    }

    // MARK: Footnote bodies

    @Test(arguments: [
        "epub:type='footnote'", "epub:type='footnotes'", "epub:type='endnote'",
        "epub:type='endnotes'", "epub:type='rearnote'", "epub:type='rearnotes'",
        "epub:type='backmatter footnotes'", "role='doc-footnote'", "role='doc-endnote'",
        "role='doc-endnotes'", "data-type='footnote'", "data-type='footnotes'",
    ])
    func footnoteBodiesLeaveNoText(marking: String) throws {
        let html = "<p>Before</p><aside \(marking) id='n'><p id='inner'>The note.</p></aside><p>After</p>"
        #expect(try texts(html) == ["Before", "After"])
        #expect(try anchors(html) == ["n": 1, "inner": 1])
    }

    @Test func aDocumentOfOnlyNotesHasNoParagraphs() throws {
        let result = try extractParagraphs(
            html: "<body epub:type='footnotes' id='b'><h2 id='h'>Notes</h2><p>One.</p></body>")
        #expect(result.paragraphs.isEmpty)
        #expect(result.anchors == ["b": 0, "h": 0])
    }

    @Test(arguments: [
        "", "epub:type='bodymatter chapter'", "epub:type='sidebar'", "role='doc-chapter'",
        "class='footnote-text'", "data-type='note'", "data-type='chapter'", "aria-hidden='true'",
        "class='hidden'",
    ])
    func otherSectionsKeepTheirText(marking: String) throws {
        #expect(try texts("<aside \(marking)><p>Kept.</p></aside>") == ["Kept."])
    }

    @Test(arguments: [
        "class='footnote'", "class='footnotes'", "class='x Footnote y'",
    ])
    func footnoteBodiesKnownByClassLeaveNoText(marking: String) throws {
        let html = "<p>Before</p><div \(marking) id='n'><p id='inner'>The note.</p></div><p>After</p>"
        #expect(try texts(html) == ["Before", "After"])
        #expect(try anchors(html) == ["n": 1, "inner": 1])
    }

    @Test(arguments: ["footnote-text", "footnotes-intro", "has-footnotes"])
    func classesThatOnlyMentionFootnotesKeepTheirText(name: String) throws {
        #expect(try texts("<p class='\(name)'>Kept.</p>") == ["Kept."])
    }

    // MARK: Page numbers

    @Test(arguments: [
        "<span epub:type='pagebreak' id='pg'>12</span>",
        "<span role='doc-pagebreak' id='pg'>12</span>",
        "<span class='pagenum' id='pg'>[Pg 12]</span>",
        "<span class='pageno' id='pg'>12</span>",
        "<span class='x page-number' id='pg'>12</span>",
        "<span class='pagenum'><a id='pg'></a>{12}</span>",
    ])
    func pageNumbersLeaveNoText(marker: String) throws {
        let html = "<p>A long \(marker)sentence.</p>"
        #expect(try texts(html) == ["A long sentence."])
        #expect(try anchors(html) == ["pg": 0])
    }

    @Test func aPageNumberBetweenParagraphsPointsAtTheNextOne() throws {
        let html = "<p>Zero</p><div class='pagenum' id='pg'>2</div><p>One</p>"
        #expect(try texts(html) == ["Zero", "One"])
        #expect(try anchors(html) == ["pg": 1])
    }

    @Test func aPageNumberDoesNotSplitTheTextAroundIt() throws {
        #expect(
            try texts("<div>A long <div class='pagenum'>3</div> sentence.</div>")
                == ["A long sentence."])
    }

    @Test(arguments: ["page", "pagenumbering", "title-page"])
    func otherPageClassesKeepTheirText(name: String) throws {
        #expect(try texts("<p class='\(name)'>Kept.</p>") == ["Kept."])
    }

    // MARK: Hidden content

    @Test func aPageNumberHiddenBesideItsMarkerLeavesNoText() throws {
        let marker =
            "<span aria-labelledby='pg' epub:type='pagebreak' id='page' role='doc-pagebreak'/>"
            + "<span hidden='hidden' id='pg'>2</span>"
        let html = "<p>\(marker)First words and \(marker)more.</p>"
        #expect(try texts(html) == ["First words and more."])
        #expect(try anchors(html) == ["page": 0, "pg": 0])
    }

    @Test func aHiddenBlockLeavesNoTextButKeepsItsIds() throws {
        let html = "<p>Before</p><div hidden='' id='h'><p id='inner'>Unseen.</p></div><p>After</p>"
        #expect(try texts(html) == ["Before", "After"])
        #expect(try anchors(html) == ["h": 1, "inner": 1])
    }

    // MARK: Gaps and callouts

    @Test(arguments: [("1.", "They"), ("From:", "Ann"), ("1", "THE")])
    func anEmptyStyledSpanAfterAPointOrNumberIsAGap(before: String, after: String) throws {
        let html = "<p>\(before)<span class='sp'/>\(after)</p>"
        #expect(try texts(html) == ["\(before) \(after)"])
    }

    @Test(arguments: [("3.", "14"), ("19", "84"), ("10:", "30")])
    func anEmptyStyledSpanNeverSplitsANumber(before: String, after: String) throws {
        #expect(try texts("<p>\(before)<span class=x></span>\(after)</p>") == [before + after])
    }

    @Test(arguments: [("Item 3.", "14 pies."), ("In 19", "84.")])
    func theRestOfANumberStaysJoinedAcrossElements(before: String, after: String) throws {
        #expect(try texts("<p>\(before)<span class=x></span><i>\(after)</i></p>") == [before + after])
    }

    @Test(arguments: [
        "rec<span class='sp'></span>ord", "re:<span class='x' id='p3'></span>ord",
        "re:<span></span>ord", "re:<span epub:type='x' class='x'></span>ord",
    ])
    func otherEmptySpansDoNotSplitWords(markup: String) throws {
        let text = try #require(try texts("<p>\(markup)</p>").first)
        #expect(!text.contains(" "))
    }

    @Test(arguments: ["1", " 12 "])
    func aCalloutDrawnAsATinyNumberedPictureLeavesNothing(number: String) throws {
        let callout = "<img src='n.png' alt='\(number)' width='12' height='12'/>"
        let html =
            "<pre>send(); <a href='#c' id='co'>\(callout)</a></pre><dl><dt>\(callout)</dt><dd>Why.</dd></dl>"
        #expect(try texts(html) == ["send();", "Why."])
        // Like any left-out content at a paragraph's end, the id falls to the next one.
        #expect(try anchors(html) == ["co": 1])
    }

    @Test(arguments: [
        "<img src='c.png' alt='A chart of 2 lines' width='12' height='12'/>",
        "<img src='c.png' width='12' height='12'/>",
        "<img src='page.png' alt='12'/>",
        "<img src='page.png' alt='12' width='600' height='900'/>",
    ])
    func otherPicturesAreStillNoted(picture: String) throws {
        #expect(try paragraphs(picture).map(\.kind) == [.imageNote])
    }

    // MARK: Self-closed elements

    @Test(arguments: ["<p/>", "<i/>", "<table/>"])
    func aSelfClosedElementInTheBodyDoesNotSwallowOrRestyleTheText(element: String) throws {
        let result = try paragraphs("<body>\(element)<p>One</p>\(element)<p>Two</p></body>")
        #expect(result.map(\.text) == ["One", "Two"])
        #expect(result.allSatisfy { $0.kind == .text && $0.emphasis.isEmpty })
    }

    @Test(arguments: ["<p/>", "<i/>", "<table/>"])
    func aSelfClosedElementInsideTextLeavesTheRestUnchanged(element: String) throws {
        let result = try paragraphs("<div>One \(element)two</div><p>Three</p>")
        #expect(result.map(\.text).joined(separator: " ") == "One two Three")
        #expect(result.allSatisfy { $0.emphasis.isEmpty })
    }

    // MARK: Tolerance and whitespace

    @Test func messyMarkupParsesCleanly() throws {
        #expect(
            try texts("<div><p>  One&nbsp;&nbsp;two \n\t three  <p><b>Four<p>&nbsp;</p>")
                == ["One two three", "Four"])
    }

    @Test(arguments: ["", "<html><body></body></html>", "<p> </p><div><br/></div>"])
    func emptyDocumentsHaveNoParagraphs(html: String) throws {
        #expect(try paragraphs(html).isEmpty)
    }

    // MARK: Emphasis

    @Test func italicAndBoldSurvive() throws {
        let paragraph = try #require(
            try paragraphs(
                "<p>A 🐭 <i>very small</i> and <strong><em>bold</em></strong> <b>mouse</b>.</p>"
            ).first)
        #expect(paragraph.text == "A 🐭 very small and bold mouse.")
        #expect(emphasised(paragraph, .italic) == ["very small", "bold"])
        #expect(emphasised(paragraph, .bold) == ["bold mouse"])
    }

    @Test func emphasisExcludesSurroundingSpace() throws {
        let paragraph = try #require(try paragraphs("<p>a<i> b </i>c</p>").first)
        #expect(paragraph.text == "a b c")
        #expect(emphasised(paragraph, .italic) == ["b"])
    }

    @Test func emphasisCarriesAcrossASplit() throws {
        let result = try paragraphs("<p><i>One<br/><br/>Two</i> three</p>")
        #expect(result.map(\.text) == ["One", "Two three"])
        #expect(result.map { emphasised($0, .italic) } == [["One"], ["Two"]])
    }

    // MARK: Anchors

    @Test func idsOnBlocksPointAtTheirParagraph() throws {
        #expect(
            try anchors("<body id='top'><p id='a'>A</p>loose<div id='b'><p id='c'>C</p></div></body>")
                == ["top": 0, "a": 0, "b": 2, "c": 2])
    }

    @Test func idsInsideABlockPointAtThatParagraph() throws {
        #expect(
            try anchors("<p>Zero</p><p>One <span id='s'>two</span> <a id='e'/>three</p>")
                == ["s": 1, "e": 1])
    }

    @Test func idsBetweenBlocksPointAtTheNextParagraph() throws {
        let html = "<p>Zero</p><a id='a'></a><div id='w'></div><a id='x'/><p>One</p><div id='d'/><p>Two</p>"
        #expect(try texts(html) == ["Zero", "One", "Two"])
        #expect(try anchors(html) == ["a": 1, "w": 1, "x": 1, "d": 2])
    }

    @Test func idsAfterASplitPointAtTheNewParagraph() throws {
        #expect(try anchors("<div>One<br/><br/><a id='a'></a>Two</div>") == ["a": 1])
    }

    @Test func idsOnSkippedContentAreKept() throws {
        let html =
            "<p>Zero</p><table id='t'><tr><td id='cell'>x</td></tr></table><p>One<sup id='m'><a id='r' href='#n'>1</a></sup> two</p>"
        #expect(try anchors(html) == ["t": 1, "cell": 1, "m": 1, "r": 1])
    }

    @Test func idsOnImagesPointAtTheNote() throws {
        #expect(try anchors("<p>Zero</p><p id='p'><img id='i' src='a'/></p><p>Two</p>") == ["p": 1, "i": 1])
    }

    @Test func anIdAfterTheLastParagraphPointsPastTheEnd() throws {
        #expect(try anchors("<p>Zero</p><a id='end'></a>") == ["end": 1])
    }
}
