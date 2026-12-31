import Foundation
import Testing

@testable import ReaderCore

struct PDFTextCleanupTests {
    private func line(
        _ text: String, size: Double = 10, emphasis: [(NSRange, Emphasis)] = [], outline: Bool = false
    ) -> PDFLine {
        PDFLine(text: text, fontSize: size, isHeadingCandidate: outline, emphasis: emphasis)
    }

    private func clean(_ pages: [[PDFLine]]) -> PDFText {
        cleanPDFText(pages.enumerated().map { PDFPageLines(pageIndex: $0, lines: $1) })
    }

    private func texts(_ pages: [[PDFLine]]) -> [String] {
        clean(pages).paragraphs.map(\.text)
    }

    private func texts(_ lines: [String]) -> [String] {
        texts([lines.map { line($0) }])
    }

    private let full = "and this line runs on to the full width of the page as most do"

    @Test func wrappedLinesAreJoinedUntilABlankOne() {
        #expect(
            texts(["One line", "and another.", "", "A new one."]) == [
                "One line and another.", "A new one.",
            ])
    }

    @Test func aShortLineThatEndsASentenceEndsItsParagraph() {
        #expect(
            texts([full, full, "the end.", full, full + ".", full]) == [
                "\(full) \(full) the end.", "\(full) \(full). \(full)",
            ])
    }

    @Test func listItemsStartParagraphs() {
        #expect(
            texts(["The choices are:", "• one of them", "• another", "1. a first", "2. a second"])
                == ["The choices are:", "• one of them", "• another", "1. a first", "2. a second"])
    }

    @Test func aNumberAtTheStartOfAWrappedLineIsNotAList() {
        #expect(
            texts(["as it says in chapter", "12. There is more."]) == [
                "as it says in chapter 12. There is more."
            ])
    }

    @Test(arguments: ["-", "\u{AD}", "\u{2010}"])
    func aWordBrokenAtAHyphenIsMadeWhole(hyphen: String) {
        #expect(texts(["a fine exam\(hyphen)", "ple of it"]) == ["a fine example of it"])
    }

    @Test func aHyphenBeforeACapitalOrADashStays() {
        #expect(texts(["the Anglo-", "Saxon way -", "or not"]) == ["the Anglo-Saxon way - or not"])
    }

    @Test func emphasisStaysOnItsWordsAcrossJoins() {
        // "😀" is two UTF-16 units.
        let lines = [
            line("😀 is exam-", emphasis: [(NSRange(location: 6, length: 5), .italic)]),
            line("ple and", emphasis: [(NSRange(location: 0, length: 3), .italic)]),
            line("more here", emphasis: [(NSRange(location: 0, length: 4), .bold)]),
        ]
        let paragraph = clean([lines]).paragraphs[0]
        #expect(paragraph.text == "😀 is example and more here")
        let marked = paragraph.emphasis.map { (paragraph.text as NSString).substring(with: $0.0) }
        #expect(marked == ["example", "more"])
    }

    @Test func emphasisThatRunsOverALineBreakIsOneRange() {
        let lines = [
            line("so very", emphasis: [(NSRange(location: 3, length: 4), .italic)]),
            line("much so", emphasis: [(NSRange(location: 0, length: 4), .italic)]),
        ]
        let emphasis = clean([lines]).paragraphs[0].emphasis
        #expect(emphasis.map(\.0) == [NSRange(location: 3, length: 9)])
    }

    @Test func repeatedHeadersFootersAndPageNumbersAreDropped() {
        let pages = (1...4).map { number in
            [
                line("\(number) The Running Title"), line("Body of page \(number)."),
                line("Draft copy \(number)"), line("Page \(number)"),
            ]
        }
        #expect(texts(pages) == (1...4).map { "Body of page \($0)." })
    }

    @Test func headsAndFeetOfSeveralLinesAreDropped() {
        let pages = ["a", "b", "c", "d"].map { letter in
            [
                line("NIST SP 800-63B"), line("Digital Identity Guidelines"), line("Lifecycle Management"),
                line("Body \(letter)."), line("This publication is free."), line("From the server."),
            ]
        }
        #expect(texts(pages) == ["Body a.", "Body b.", "Body c.", "Body d."])
    }

    @Test func noMoreThanFourLinesAreTakenFromAnEdge() {
        let pages = ["a", "b", "c", "d"].map { letter in
            ["One", "Two", "Three", "Four", "Five"].map { line("Head \($0).") } + [line("Body \(letter).")]
        }
        #expect(texts(pages) == ["a", "b", "c", "d"].map { "Head Five. Body \($0)." })
    }

    @Test func aBodyLineUnderAHeadThatDiffersOnlyInItsNumbersStays() {
        let pages = (1...4).map { number in
            [
                line("The Running Title"), line("Exercise \(number)."),
                line("Its answer is below \(number * 7)."),
            ]
        }
        #expect(texts(pages).joined(separator: " ").contains("Exercise 3."))
    }

    @Test func labelsThatDifferOnlyInTheirNumbersAreNotRunningFeet() {
        let pages = (1...4).map { number in
            [line("Text of page \(number) and more."), line("[SP 800-\(number * 11)]")]
        }
        #expect(texts(pages).joined(separator: " ").contains("[SP 800-33]"))
    }

    @Test(arguments: ["# of 9", "A-#", "p. #", "Pg #", "[#]"])
    func aShortNumberedFootThatCountsThePagesIsDropped(form: String) {
        let pages = ["a", "b", "c", "d"].enumerated().map { page, letter in
            [line("Body \(letter)."), line(form.replacing("#", with: "\(page + 1)"))]
        }
        #expect(texts(pages) == ["Body a.", "Body b.", "Body c.", "Body d."])
    }

    private func bold(_ text: String, size: Double) -> PDFLine {
        PDFLine(text: text, fontSize: size, isBold: true)
    }

    @Test func aBoldLineALittleLargerThanTheTextIsAHeading() {
        let body = [line(full), line(full + ".")]
        let pages = [
            [bold("Abstract", size: 11)] + body + [line(""), bold("1. Introduction", size: 12)] + body
        ]
        let headings = clean(pages).paragraphs.filter { $0.kind == .heading }
        #expect(headings.map(\.text) == ["Abstract", "1. Introduction"])
    }

    @Test(arguments: ["1. Introduction", "3.1 Residual Learning", "B. Proofs", "Abstract"])
    func aLineNamedLikeASectionAndALittleLargerIsAHeading(name: String) {
        let body = [line(full), line(full + ".")]
        let pages = [body + [line(""), line(name, size: 11), line("")] + body]
        #expect(clean(pages).paragraphs.filter { $0.kind == .heading }.map(\.text) == [name])
    }

    @Test(arguments: ["A Study in Scarlet", "0 0 1 2 3", "Abstract ideas"])
    func otherLinesALittleLargerAreNot(text: String) {
        let body = [line(full), line(full + ".")]
        let pages = [body + [line(""), line(text, size: 11), line("")] + body]
        #expect(clean(pages).paragraphs.allSatisfy { $0.kind == .text })
    }

    @Test func boldTextAtBodySizeAndRunInsAreNotHeadings() {
        let body = [line(full), line(full + ".")]
        // A table's cell, then words that open a paragraph set a little large.
        let pages = [
            body + [line(""), bold("Total", size: 10), line("")] + body
                + [line(""), bold("Definition of the term", size: 11), line("goes on here.", size: 11)]
        ]
        #expect(clean(pages).paragraphs.allSatisfy { $0.kind == .text })
    }

    @Test func aBoldParagraphIsNotAHeading() {
        let lines = Array(repeating: bold(full, size: 11), count: 3)
        let body = (0..<9).map { _ in line(full) }
        #expect(clean([lines + [line("")] + body]).paragraphs.allSatisfy { $0.kind == .text })
    }

    @Test(arguments: ["7", "xiv", "IV", "Page 3 of 9", "12 / 40", "— 12 —", "-2-"])
    func aPageNumberOnItsOwnIsDropped(number: String) {
        #expect(texts([[line("Words here."), line(number)]]) == ["Words here."])
    }

    @Test(arguments: ["mix", "did", "civil", "Iv", "iiii", "vv"])
    func aWordOfRomanLettersIsKept(word: String) {
        // "mix" is the one of these that is also a numeral.
        let kept = word == "mix" ? [] : [word]
        #expect(texts([[line("Words here."), line(""), line(word)]]) == ["Words here."] + kept)
    }

    /// Pages of three lines of which only the first may repeat.
    private func pages(_ count: Int, head: (Int) -> String?) -> [[PDFLine]] {
        (0..<count).map { page in
            let letter = String(UnicodeScalar(UInt8(ascii: "a") + UInt8(page)))
            return [head(page).map { line($0) }, line("Text \(letter)."), line("End \(letter).")]
                .compactMap { $0 }
        }
    }

    private func kept(_ head: String, on found: Set<Int>) -> Int {
        texts(pages(20) { found.contains($0) ? head : nil }).count { $0.contains(head) }
    }

    @Test(arguments: [[0, 7, 14], [3, 4, 12, 13], [0, 4, 8]])
    func aLineThatComesBackOnTooFewPagesFarApartIsKept(found: [Int]) {
        #expect(kept("Seen here", on: Set(found)) == found.count)
    }

    @Test(arguments: [[5, 6, 7], [5, 7, 9], [2, 5, 8, 11]])
    func aHeadOnSeveralNearbyPagesIsDropped(found: [Int]) {
        #expect(kept("3. The Chapter", on: Set(found)) == 0)
    }

    @Test func onlyTheNearbyPagesOfAHeadLoseIt() {
        #expect(kept("Seen here", on: [1, 2, 3, 15]) == 1)
    }

    @Test func aParagraphSplitByAChapterHeadIsJoined() {
        // Heads on every other page of one chapter in a long document.
        let lines = (0..<20).map { page in
            let letter = String(UnicodeScalar(UInt8(ascii: "a") + UInt8(page)))
            let head = [4, 6, 8].contains(page) ? [line("Chapter 3: Shells \(page)")] : []
            return head + [line("\(letter) starts and"), line(""), line("\(letter) goes on to")]
        }
        let joined = texts(lines).joined(separator: "\n")
        #expect(!joined.contains("Shells"))
        #expect(joined.contains("d goes on to e starts and"))
        #expect(joined.contains("f goes on to g starts and"))
    }

    @Test(arguments: [
        "1.1 What is Bash? . . . . . . . 1", "Introduction........12", "Preface .... iv",
        "A title . . . .7",
    ])
    func aPrintedContentsEntryIsDropped(entry: String) {
        let result = clean([[line(full), line(entry, size: 20), line(full + ".")]])
        #expect(result.paragraphs.map(\.text) == ["\(full) \(full)."])
        #expect(result.headingSizes.isEmpty)
    }

    @Test(arguments: [
        "Wait.... 12 people came", "and so on... 3", "He stopped . . . .", "See version 1.2.3.4",
        "Trailing off.... did",
    ])
    func otherDotsAreKept(text: String) {
        #expect(texts([text]) == [text])
    }

    @Test func headingsThatDifferOnlyInNumberAreNotRunningHeaders() {
        let pages = (1...4).map { [line("Chapter \($0)", size: 20), line(full + " \(full).")] }
        let headings = clean(pages).paragraphs.filter { $0.kind == .heading }.map(\.text)
        #expect(headings == ["Chapter 1", "Chapter 2", "Chapter 3", "Chapter 4"])
    }

    @Test func aLargeShortLineIsAHeading() {
        let result = clean([[line("A Title", size: 16), line(full), line(full + ".")]])
        #expect(result.paragraphs.map(\.kind) == [.heading, .text])
        #expect(result.headingSizes == [0: 16])
    }

    @Test func theBodySizeIsThatOfMostOfTheText() {
        // More lines are small print than body text, but fewer characters.
        let small = (0..<5).map { _ in line("note.", size: 8) }
        let result = clean([[line(full + " " + full)] + small])
        #expect(result.paragraphs.allSatisfy { $0.kind == .text })
    }

    @Test func aWrappedHeadingIsOneAndTwoFromTheOutlineAreTwo() {
        let wrapped = [line("A Very Long", size: 20), line("Title", size: 20), line(full)]
        #expect(texts([wrapped]) == ["A Very Long Title", full])
        let named = [line("First", outline: true), line("Second", outline: true), line(full)]
        #expect(clean([named]).paragraphs.map(\.kind) == [.heading, .heading, .text])
    }

    /// Three lines of large type, more than a heading may hold between them.
    private let lead = [
        "a lead paragraph set in large type, which wraps",
        "over several lines that are each short enough to",
        "pass for a heading if they were judged one by one",
    ]

    /// Enough body text to set the usual size.
    private var bodyText: [PDFLine] {
        [line("")] + (0..<8).map { _ in line(full) }
    }

    @Test func aLongRunOfLargeLinesIsText() {
        let result = clean([lead.map { line($0, size: 16) } + bodyText])
        #expect(result.paragraphs[0].text == lead.joined(separator: " "))
        #expect(result.paragraphs.allSatisfy { $0.kind == .text })
        #expect(result.headingSizes.isEmpty)
    }

    @Test(arguments: [1, 2])
    func aLongRunOfLargeLinesGoesOnOverThePageBreak(split: Int) {
        let pages = [
            bodyText + [line("")] + lead[..<split].map { line($0, size: 16) },
            lead[split...].map { line($0, size: 16) },
        ]
        let result = clean(pages)
        #expect(result.paragraphs.last?.text == lead.joined(separator: " "))
        #expect(result.paragraphs.allSatisfy { $0.kind == .text })
    }

    @Test func aBodySizeHeadingFromTheOutlineIsNotStrippedAsAHead() {
        let pages = ["one", "two", "six", "ten"].enumerated().map { page, word in
            [line("The Shell", outline: page == 0), line("Body \(word).")]
        }
        #expect(texts(pages) == ["The Shell", "Body one.", "Body two.", "Body six.", "Body ten."])
        #expect(clean(pages).paragraphs[0].kind == .heading)
    }

    @Test func aRunningHeadOnTheDestinationPageBesideItsHeadingIsStripped() {
        let pages = ["one", "two", "six"].enumerated().map { page, word in
            let heading = page == 0 ? [line("The Shell", outline: true)] : []
            return [line("The Shell", outline: page == 0)] + heading + [line("Body \(word)."), line("End.")]
        }
        #expect(texts(pages).filter { $0 == "The Shell" }.count == 1)
    }

    @Test func aParagraphGoesOnOverThePageBreak() {
        let pages = [[line("it was cut in the mid-")], [line("dle of a word.")]]
        #expect(texts(pages) == ["it was cut in the middle of a word."])
        #expect(clean(pages).pageToParagraph == [0: 0])
    }

    @Test(arguments: [("It ended.", "then more"), ("it did not end", "Then more")])
    func aNewPageOtherwiseStartsAParagraph(first: String, second: String) {
        #expect(texts([[line(first)], [line(second)]]) == [first, second])
    }

    @Test func eachPageLeadsToTheFirstParagraphThatStartsOnOrAfterIt() {
        let pages = [[line("One starts")], [line("and ends.")], [], [line("Two.")], []]
        #expect(clean(pages).pageToParagraph == [0: 0, 1: 1, 2: 1, 3: 1])
    }
}
