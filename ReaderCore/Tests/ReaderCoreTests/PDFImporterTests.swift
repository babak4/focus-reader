import CoreText
import CryptoKit
import Foundation
import PDFKit
import Testing

@testable import ReaderCore

struct PDFImporterTests {
    private let full = "and this line runs on to the full width of the page as most do"

    private func book(_ fixture: PDFFixture, name: String = "file") throws -> Book {
        try importPDF(data: fixture.data(), fileName: name)
    }

    private func texts(_ book: Book) -> [String] {
        book.chapters.flatMap(\.paragraphs).map(\.text)
    }

    private func contents(_ book: Book) -> [String] {
        book.toc.map { entry in
            "\(entry.depth) \(entry.title) @\(entry.position.chapter),\(entry.position.paragraph)"
        }
    }

    /// A page of body text under a heading of the same size.
    private func page(_ heading: String, size: Double = 12) -> [DrawnLine] {
        [DrawnLine(heading, y: 100, size: size, font: "Times-Bold")]
            + drawnLines(["The text of \(heading) is here."], from: 140)
    }

    @Test func aStampDownTheMarginIsLeftOut() throws {
        let stamp = DrawnLine("arXiv:1512.03385v1", x: 30, y: 500, size: 20, isSideways: true)
        let book = try book(PDFFixture(pages: [drawnLines([full, full + "."]) + [stamp]]))
        #expect(texts(book) == ["\(full) \(full)."])
    }

    @Test func aPageSetSidewaysIsStillRead() throws {
        let lines = [
            DrawnLine("A turned table of results", x: 100, y: 700, isSideways: true),
            DrawnLine("and what it shows.", x: 114, y: 700, isSideways: true),
            DrawnLine("12", y: 760),
        ]
        let words = try texts(book(PDFFixture(pages: [lines]))).joined(separator: " ")
        #expect(words.contains("A turned table of results"))
        #expect(words.contains("and what it shows."))
    }

    private func page(of fixture: PDFFixture) throws -> PDFPage {
        try #require(PDFDocument(data: fixture.data())?.page(at: 0))
    }

    @Test func aPageThatRaisesIsAskedAgain() throws {
        let page = try page(of: PDFFixture(pages: [drawnLines(["Words."])]))
        // Made by hand: PDFKit's own could raise here, outside the lock.
        let font = NSAttributedString.Key("NSFont")
        let helvetica = CTFontCreateWithName("Helvetica" as CFString, 12, nil)
        var asked = 0
        let read = readLines(page) { _ in
            asked += 1
            return asked < 3 ? nil : NSAttributedString(string: "Words.", attributes: [font: helvetica])
        }
        #expect(asked == 3)
        #expect(!read.isPlain)
        #expect(read.lines.map(\.text) == ["Words."])
        #expect(read.lines.allSatisfy { $0.fontSize > 0 })
    }

    @Test func aPageWhoseFontsCannotBeReadIsReadWithoutThem() throws {
        let page = try page(of: PDFFixture(pages: [drawnLines([full, full + "."])]))
        var asked = 0
        let read = readLines(page) { _ in
            asked += 1
            return nil
        }
        #expect(asked == 3)
        #expect(read.isPlain)
        #expect(read.lines.map(\.text) == [full, full + "."])
        #expect(read.lines.allSatisfy { $0.fontSize == 0 })
        let text = cleanPDFText([PDFPageLines(pageIndex: 0, lines: read.lines)])
        #expect(text.paragraphs.map(\.text) == ["\(full) \(full)."])
        #expect(text.headingSizes.isEmpty)
    }

    @Test func theTitleIsTheDocumentsOrElseTheFileName() throws {
        let fixture = PDFFixture(pages: [drawnLines(["Words."])])
        let data = fixture.data()
        let untitled = try importPDF(data: data, fileName: "My File")
        #expect(untitled.title == "My File")
        #expect(untitled.id == SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
        #expect(contents(untitled) == ["0 My File @0,0"])
        #expect(untitled.chapters.map(\.title) == ["My File"])
        var titled = fixture
        titled.title = "The Title"
        #expect(try book(titled).title == "The Title")
        #expect(try importPDF(data: data, fileName: "a", id: "given").id == "given")
    }

    @Test func wrappedLinesMakeOneParagraphAndAWiderGapOrAnIndentANewOne() throws {
        let lines =
            drawnLines([full, full, "an exam-", "ple of it"])
            + drawnLines(["After a gap " + full, full], from: 164)
            + [DrawnLine("Indented " + full, x: 90, y: 192)]
            + drawnLines([full], from: 206)
        #expect(
            try texts(book(PDFFixture(pages: [lines]))) == [
                "\(full) \(full) an example of it", "After a gap \(full) \(full)", "Indented \(full) \(full)",
            ])
    }

    @Test func theIndentedLinesOfAListItemStayWithIt() throws {
        let lines = [
            DrawnLine("• an item that is long enough to", y: 100),
            DrawnLine("be wrapped twice over and then", x: 82, y: 114),
            DrawnLine("stops.", x: 82, y: 128),
            DrawnLine("• another", y: 142),
        ]
        #expect(
            try texts(book(PDFFixture(pages: [lines]))) == [
                "• an item that is long enough to be wrapped twice over and then stops.", "• another",
            ])
    }

    @Test func paragraphsOfOneIndentedLineStayApart() throws {
        let lines = [
            DrawnLine(full + ".", x: 90, y: 100), DrawnLine(full + ".", x: 90, y: 114),
            DrawnLine(full, y: 128),
        ]
        #expect(try texts(book(PDFFixture(pages: [lines]))) == [full + ".", "\(full). \(full)"])
    }

    @Test func ligaturesAreSpeltOut() throws {
        let lines = [DrawnLine("The \u{FB01}rst o\u{FB03}ce", y: 100)]
        #expect(try texts(book(PDFFixture(pages: [lines]))) == ["The first office"])
    }

    @Test func aSecondColumnIsNotABreakAtEveryLine() throws {
        let left = (1...4).map { "left line \($0)" }
        let right = (1...4).map { "right line \($0)" }
        let lines = drawnLines(left) + drawnLines(right, x: 320)
        #expect(try texts(book(PDFFixture(pages: [lines]))) == [(left + right).joined(separator: " ")])
    }

    @Test func boldAndItalicWordsAreMarked() throws {
        let lines = [
            DrawnLine("Plain words then", y: 100),
            DrawnLine("slanted ones", y: 114, font: "Times-Italic"),
            DrawnLine("and heavy ones", y: 128, font: "Times-Bold"),
        ]
        let paragraph = try book(PDFFixture(pages: [lines])).chapters[0].paragraphs[0]
        let text = paragraph.text as NSString
        #expect(paragraph.text == "Plain words then slanted ones and heavy ones")
        #expect(paragraph.emphasis.map { text.substring(with: $0.0) } == ["slanted ones", "and heavy ones"])
        #expect(paragraph.emphasis.map(\.1) == [.italic, .bold])
    }

    @Test func headersFootersAndPageNumbersAreLeftOut() throws {
        let bodies = ["First words.", "Other ones.", "The last."]
        let pages = bodies.enumerated().map { index, body in
            [DrawnLine("The Running Title", y: 40)] + drawnLines([body])
                + [DrawnLine("\(index + 1)", x: 300, y: 750)]
        }
        #expect(try texts(book(PDFFixture(pages: pages))) == bodies)
    }

    @Test func aParagraphCutByThePageIsJoined() throws {
        let pages = [drawnLines(["it goes on to"]), drawnLines(["the next page."])]
        #expect(try texts(book(PDFFixture(pages: pages))) == ["it goes on to the next page."])
    }

    @Test func theOutlineDividesTheChaptersAndKeepsItsNesting() throws {
        let fixture = PDFFixture(
            pages: [page("Preface"), page("One"), page("One point one"), page("Two")],
            outline: [
                DrawnEntry("One", page: 1, [DrawnEntry("One point one", page: 2)]),
                DrawnEntry("Two", page: 3),
            ])
        let book = try book(fixture, name: "Manual")
        #expect(book.chapters.map(\.title) == ["Manual", "One", "Two"])
        #expect(contents(book) == ["0 One @1,0", "1 One point one @1,2", "0 Two @2,0"])
        #expect(book.chapters[1].paragraphs[0].kind == .heading)
    }

    @Test func anEntryWrappingTheWholeOutlineGivesItsChildrenTheChapters() throws {
        let fixture = PDFFixture(
            pages: [page("The Book"), page("One"), page("Two")],
            outline: [
                DrawnEntry(
                    "The Book", page: 0, [DrawnEntry("One", page: 1), DrawnEntry("Two", page: 2)])
            ])
        let book = try book(fixture)
        #expect(book.chapters.map(\.title) == ["The Book", "One", "Two"])
        #expect(contents(book) == ["0 The Book @0,0", "1 One @1,0", "1 Two @2,0"])
    }

    @Test func entriesOnOnePageFindTheirOwnHeadings() throws {
        let lines =
            drawnLines(["Something before."])
            + [DrawnLine("1.1  First Part", y: 130)] + drawnLines(["Its text."], from: 160)
            + [DrawnLine("1.2  Second Part", y: 190)] + drawnLines(["More text."], from: 220)
        let fixture = PDFFixture(
            pages: [lines],
            outline: [DrawnEntry("first part", page: 0), DrawnEntry("2 SECOND PART", page: 0)])
        let book = try book(fixture)
        #expect(contents(book) == ["0 first part @1,0", "0 2 SECOND PART @2,0"])
        #expect(book.chapters[1].paragraphs.map(\.kind) == [.heading, .text])
    }

    @Test func anEntryWithoutAMatchStartsWhereItsPageDoes() throws {
        let fixture = PDFFixture(
            pages: [drawnLines(["One."]), drawnLines(["Two."])],
            outline: [DrawnEntry("Elsewhere", page: 1), DrawnEntry("Nowhere", page: nil)])
        #expect(try contents(book(fixture)) == ["0 Elsewhere @1,0"])
    }

    @Test func withoutAnOutlineTheLargestRepeatedHeadingsStartChapters() throws {
        let pages = [
            page("The Name", size: 30), page("First", size: 20), page("A detail", size: 16),
            page("Second", size: 20),
        ]
        let book = try book(PDFFixture(pages: pages))
        #expect(book.chapters.map(\.title) == ["The Name", "First", "Second"])
        #expect(contents(book) == ["0 The Name @0,0", "0 First @1,0", "1 A detail @1,2", "0 Second @2,0"])
    }

    @Test func aFileThatIsTooLargeIsRefused() {
        let data = PDFFixture(pages: [drawnLines(["Words."])]).data()
        #expect(throws: ImportError.tooLarge) {
            try importPDF(data: data, fileName: "a", maxFileSize: data.count - 1)
        }
    }

    @Test func otherContentsAreNotAPDF() {
        #expect(throws: ImportError.notAPDF) { try importPDF(data: Data("Words".utf8), fileName: "a") }
        #expect(throws: ImportError.notAPDF) { try importPDF(data: Data(), fileName: "a") }
    }

    @Test func theHeaderMayComeAfterOtherBytes() throws {
        let data = Data("junk\n".utf8) + handmadePDF(catalog: "", extra: [])
        #expect(try texts(importPDF(data: data, fileName: "a")) == ["Some words to read."])
    }

    @Test func aBrokenFileIsDamaged() {
        #expect(throws: ImportError.damaged) {
            try importPDF(data: Data("%PDF-1.7\nnothing more".utf8), fileName: "a")
        }
    }

    @Test func aPasswordProtectedFileIsRefused() {
        let fixture = PDFFixture(pages: [drawnLines(["Words."])], password: "secret")
        #expect(throws: ImportError.copyProtected) { try book(fixture) }
    }

    @Test func pagesWithoutTextHaveNothingToRead() {
        #expect(throws: ImportError.noReadableText) { try book(PDFFixture(pages: [[], []])) }
    }

    @Test func anOutlineThatLoopsComesToAnEnd() throws {
        // Object 6 is its own next sibling and its own child.
        let data = handmadePDF(
            catalog: "/Outlines 5 0 R",
            extra: [
                "<< /Type /Outlines /First 6 0 R /Last 6 0 R /Count 1 >>",
                "<< /Title (Loop) /Parent 5 0 R /Next 6 0 R /First 6 0 R /Last 6 0 R /Count 1 "
                    + "/Dest [3 0 R /Fit] >>",
            ])
        let book = try importPDF(data: data, fileName: "a")
        #expect(texts(book) == ["Some words to read."])
        #expect(book.toc.count <= 10_000)
    }

    @Test func aVeryDeepOutlineIsCutOff() throws {
        let depth = 5000
        let items = (0..<depth).map { level in
            let child = level + 1 < depth ? "/First \(level + 7) 0 R /Last \(level + 7) 0 R /Count 1" : ""
            return "<< /Title (Level \(level)) /Parent \(level + 5) 0 R /Dest [3 0 R /Fit] \(child) >>"
        }
        let data = handmadePDF(
            catalog: "/Outlines 5 0 R",
            extra: ["<< /Type /Outlines /First 6 0 R /Last 6 0 R /Count 1 >>"] + items)
        let book = try importPDF(data: data, fileName: "a")
        #expect(book.toc.count == maxContentsDepth)
    }

    @Test func aFileIsReadFromDisk() throws {
        let data = PDFFixture(pages: [drawnLines(["Words."])]).data()
        let book = try withTemporaryFile(data, extension: "pdf") { try importDocument(at: $0) }
        #expect(texts(book) == ["Words."])
    }
}
