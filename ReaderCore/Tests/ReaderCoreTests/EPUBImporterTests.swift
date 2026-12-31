import CryptoKit
import Foundation
import Testing

@testable import ReaderCore

private typealias Document = EPUBFixture.Document
private typealias Entry = EPUBFixture.Entry

/// A paragraph for each string.
private func paras(_ texts: String...) -> String {
    texts.map { "<p>\($0)</p>" }.joined()
}

/// Each chapter as its title and paragraph texts.
private func outline(_ book: Book) -> [[String]] {
    book.chapters.map { [$0.title] + $0.paragraphs.map(\.text) }
}

/// Each contents entry as "depth title: the text it points at".
private func contents(_ book: Book) -> [String] {
    book.toc.map { entry in
        let at = entry.position
        let text = book.chapters[at.chapter].paragraphs[at.paragraph].text
        return "\(entry.depth) \(entry.title): \(text)"
    }
}

private enum ContentsFormat: CaseIterable {
    case nav, ncx
}

private func fixture(_ documents: [Document], _ entries: [Entry], as format: ContentsFormat = .nav)
    -> EPUBFixture
{
    var fixture = EPUBFixture(documents: documents)
    switch format {
    case .nav: fixture.nav = entries
    case .ncx: fixture.ncx = entries
    }
    return fixture
}

private let oneChapter = [Document("a.xhtml", "<p>Some words.</p>")]

struct EPUBImporterTests {
    // MARK: Contents and chapters

    @Test(arguments: ContentsFormat.allCases)
    private func givesTitleChapterNamesAndSpineOrder(format: ContentsFormat) throws {
        // Named so that neither the file names nor the archive order match the spine.
        let book = try fixture(
            [Document("z.xhtml", paras("First.")), Document("a.xhtml", paras("Second."))],
            [Entry("Beginning", "Text/z.xhtml"), Entry("End", "Text/a.xhtml")],
            as: format
        ).importBook()

        #expect(book.title == "The Book")
        #expect(outline(book) == [["Beginning", "First."], ["End", "Second."]])
        #expect(
            book.toc.map(\.position) == [
                Position(chapter: 0, paragraph: 0, word: 0),
                Position(chapter: 1, paragraph: 0, word: 0),
            ])
    }

    @Test func theNavDocumentIsPreferredToTheNCX() throws {
        var book = EPUBFixture(documents: oneChapter)
        book.nav = [Entry("From nav", "Text/a.xhtml")]
        book.ncx = [Entry("From NCX", "Text/a.xhtml")]
        #expect(try book.importBook().chapters.map(\.title) == ["From nav"])
    }

    @Test func theNCXIsUsedWhenTheNavDocumentHasNoEntries() throws {
        var book = EPUBFixture(documents: oneChapter)
        book.nav = []
        book.ncx = [Entry("From NCX", "Text/a.xhtml")]
        #expect(try book.importBook().chapters.map(\.title) == ["From NCX"])
    }

    @Test func aChapterSpanningTwoFilesIsOneChapter() throws {
        let book = try fixture(
            [
                Document("a.xhtml", paras("One.")), Document("b.xhtml", paras("Still one.")),
                Document("c.xhtml", paras("Two.")),
            ],
            [Entry("I", "Text/a.xhtml"), Entry("II", "Text/c.xhtml")]
        ).importBook()

        #expect(outline(book) == [["I", "One.", "Still one."], ["II", "Two."]])
    }

    @Test(arguments: ContentsFormat.allCases)
    private func twoEntriesInOneFileSplitAtTheAnchor(format: ContentsFormat) throws {
        let book = try fixture(
            [Document("a.xhtml", #"<h1>I</h1><p>One.</p><h1 id="two">II</h1><p>Two.</p>"#)],
            [Entry("I", "Text/a.xhtml"), Entry("II", "Text/a.xhtml#two")],
            as: format
        ).importBook()

        #expect(outline(book) == [["I", "I", "One."], ["II", "II", "Two."]])
    }

    @Test func textBeforeTheFirstEntryBecomesAnOpeningSection() throws {
        let book = try fixture(
            [Document("front.xhtml", paras("Dedication.")), Document("a.xhtml", paras("One."))],
            [Entry("I", "Text/a.xhtml")]
        ).importBook()

        #expect(outline(book) == [["The Book", "Dedication."], ["I", "One."]])
        #expect(contents(book) == ["0 I: One."])
    }

    @Test(arguments: ContentsFormat.allCases)
    private func partsWithChaptersInSeparateFilesUseTheChapters(format: ContentsFormat) throws {
        let book = try fixture(
            [
                Document("p1.xhtml", paras("Part one.")), Document("a.xhtml", paras("A.")),
                Document("b.xhtml", paras("B.")), Document("c.xhtml", paras("C.")),
                Document("d.xhtml", paras("D.")),
            ],
            [
                Entry("Part I", "Text/p1.xhtml", [Entry("1", "Text/a.xhtml"), Entry("2", "Text/b.xhtml")]),
                Entry("Part II", nil, [Entry("3", "Text/c.xhtml"), Entry("4", "Text/d.xhtml")]),
            ],
            as: format
        ).importBook()

        // A Part's own title page stays under the Part's name.
        #expect(
            outline(book) == [
                ["Part I", "Part one."], ["1", "A."], ["2", "B."], ["3", "C."], ["4", "D."],
            ])
        #expect(
            contents(book) == [
                "0 Part I: Part one.", "1 1: A.", "1 2: B.", "0 Part II: C.", "1 3: C.", "1 4: D.",
            ])
    }

    @Test func aSingleWrappingEntryUsesItsChildren() throws {
        let book = try fixture(
            [Document("a.xhtml", paras("A.")), Document("b.xhtml", paras("B."))],
            [
                Entry(
                    "The Book", "Text/a.xhtml",
                    [Entry("1", "Text/a.xhtml"), Entry("2", "Text/b.xhtml")])
            ]
        ).importBook()

        #expect(outline(book) == [["1", "A."], ["2", "B."]])
        #expect(contents(book) == ["0 The Book: A.", "1 1: A.", "1 2: B."])
    }

    @Test func aWrappingEntryAroundPartsUsesTheChaptersInsideThem() throws {
        let documents = ["a", "b", "c", "d"].map { Document("\($0).xhtml", paras($0)) }
        let book = try fixture(
            documents,
            [
                Entry(
                    "All", nil,
                    [
                        Entry("Part I", nil, [Entry("1", "Text/a.xhtml"), Entry("2", "Text/b.xhtml")]),
                        Entry("Part II", nil, [Entry("3", "Text/c.xhtml"), Entry("4", "Text/d.xhtml")]),
                    ])
            ]
        ).importBook()

        #expect(book.chapters.map(\.title) == ["1", "2", "3", "4"])
    }

    @Test func wrappersWithOnlyOneChildKeepTheChaptersInsideThem() throws {
        let book = try fixture(
            [Document("a.xhtml", paras("A.")), Document("b.xhtml", paras("B."))],
            [
                Entry(
                    "All", nil,
                    [
                        Entry(
                            "Part I", nil,
                            [Entry("1", "Text/a.xhtml"), Entry("2", "Text/b.xhtml")])
                    ])
            ]
        ).importBook()

        #expect(outline(book) == [["1", "A."], ["2", "B."]])
        #expect(contents(book) == ["0 All: A.", "1 Part I: A.", "2 1: A.", "2 2: B."])
    }

    @Test func aPartWithASingleSubGroupUsesTheChaptersInsideIt() throws {
        let book = try fixture(
            [
                Document("p1.xhtml", paras("Part one.")), Document("a.xhtml", paras("A.")),
                Document("b.xhtml", paras("B.")), Document("c.xhtml", paras("C.")),
            ],
            [
                Entry(
                    "Part I", "Text/p1.xhtml",
                    [
                        Entry(
                            "Book One", nil,
                            [Entry("1", "Text/a.xhtml"), Entry("2", "Text/b.xhtml")])
                    ]),
                Entry("Part II", "Text/c.xhtml"),
            ]
        ).importBook()

        #expect(
            outline(book) == [
                ["Part I", "Part one."], ["1", "A."], ["2", "B."], ["Part II", "C."],
            ])
    }

    @Test func sectionsInsideOneFileAreListedButDoNotSplitTheChapter() throws {
        let book = try fixture(
            [
                Document("a.xhtml", #"<p>Start.</p><h2 id="x">X</h2><h2 id="y">Y</h2>"#),
                Document("b.xhtml", paras("Next.")),
            ],
            [
                Entry(
                    "I", "Text/a.xhtml",
                    [Entry("X", "Text/a.xhtml#x"), Entry("Y", "Text/a.xhtml#y")]),
                Entry("II", "Text/b.xhtml"),
            ]
        ).importBook()

        #expect(outline(book) == [["I", "Start.", "X", "Y"], ["II", "Next."]])
        #expect(contents(book) == ["0 I: Start.", "1 X: X", "1 Y: Y", "0 II: Next."])
    }

    @Test func withNoContentsListEachSpineFileIsAChapter() throws {
        let book = try EPUBFixture(documents: [
            Document("a.xhtml", "<h1>The River</h1><p>One.</p>"),
            Document("notes.xhtml", #"<aside epub:type="footnote">A note.</aside>"#),
            Document("b.xhtml", paras("Two.")),
        ]).importBook()

        #expect(outline(book) == [["The River", "The River", "One."], ["Section 2", "Two."]])
        #expect(contents(book) == ["0 The River: The River", "0 Section 2: Two."])
    }

    @Test func aContentsListThatLeadsNowhereCountsAsNone() throws {
        let book = try fixture(
            [Document("a.xhtml", paras("One.")), Document("b.xhtml", paras("Two."))],
            [Entry("Gone", "Text/missing.xhtml"), Entry("Web", "https://example.com/"), Entry("Bare")]
        ).importBook()

        #expect(outline(book) == [["Section 1", "One."], ["Section 2", "Two."]])
    }

    @Test func entriesAtOnePositionMakeOneChapter() throws {
        let book = try fixture(
            oneChapter,
            [Entry("First", "Text/a.xhtml"), Entry("Again", "Text/a.xhtml")]
        ).importBook()

        #expect(outline(book) == [["First", "Some words."]])
        #expect(book.toc.map(\.title) == ["First", "Again"])
    }

    @Test func entriesOutOfOrderStillGiveChaptersInSpineOrder() throws {
        let book = try fixture(
            [Document("a.xhtml", paras("One.")), Document("b.xhtml", paras("Two."))],
            [Entry("II", "Text/b.xhtml"), Entry("I", "Text/a.xhtml")]
        ).importBook()

        #expect(outline(book) == [["I", "One."], ["II", "Two."]])
    }

    // MARK: Links

    @Test(arguments: ContentsFormat.allCases)
    private func percentEncodedLinksResolve(format: ContentsFormat) throws {
        let book = try fixture(
            [
                Document("a.xhtml", paras("One.")),
                Document("chapter two é.xhtml", #"<p>Two.</p><p id="né">Three.</p>"#),
            ],
            [
                Entry("II", "Text/chapter%20two%20%C3%A9.xhtml"),
                Entry("III", "Text/chapter%20two%20%C3%A9.xhtml#n%C3%A9"),
            ],
            as: format
        ).importBook()

        #expect(outline(book) == [["The Book", "One."], ["II", "Two."], ["III", "Three."]])
    }

    @Test func linksAreRelativeToTheContentsFileAndForgiveLetterCase() throws {
        var book = fixture(
            [Document("a.xhtml", paras("One.")), Document("b.xhtml", paras("Two."))], [])
        book.nav = [Entry("unused")]
        book.files["OEBPS/nav.xhtml"] = Data(
            """
            <html><body><nav epub:type="toc"><ol>
              <li><a href="./Text/../TEXT/B.XHTML">II</a></li>
            </ol></nav></body></html>
            """.utf8)

        #expect(try outline(book.importBook()) == [["The Book", "One."], ["II", "Two."]])
    }

    @Test func aMissingAnchorFallsBackToTheStartOfTheFile() throws {
        let book = try fixture(
            [Document("a.xhtml", paras("One.")), Document("b.xhtml", paras("Two.", "Three."))],
            [Entry("II", "Text/b.xhtml#nowhere")]
        ).importBook()

        #expect(outline(book) == [["The Book", "One."], ["II", "Two.", "Three."]])
    }

    @Test func anAnchorWithNothingAfterItMeansTheNextParagraph() throws {
        let book = try fixture(
            [
                Document("a.xhtml", #"<p>One.</p><a id="end"></a>"#),
                Document("empty.xhtml"),
                Document("b.xhtml", #"<p>Two.</p><a id="end"></a>"#),
            ],
            [
                Entry("I", "Text/a.xhtml"), Entry("II", "Text/a.xhtml#end"),
                Entry("Past the end", "Text/b.xhtml#end"),
            ]
        ).importBook()

        #expect(outline(book) == [["I", "One."], ["II", "Two."]])
        #expect(contents(book) == ["0 I: One.", "0 II: Two."])
    }

    @Test func anEntryWithoutALinkTakesItsFirstChildsPlace() throws {
        let book = try fixture(
            [Document("a.xhtml", #"<p>One.</p><p id="x">Two.</p>"#)],
            [Entry("Group", nil, [Entry("X", "Text/a.xhtml#x")]), Entry("Nothing")]
        ).importBook()

        #expect(outline(book) == [["The Book", "One."], ["Group", "Two."]])
        #expect(contents(book) == ["0 Group: Two.", "1 X: Two."])
    }

    // MARK: The spine

    @Test func nonLinearItemsAreSkippedUnlessTheContentsPointAtThem() throws {
        let book = try fixture(
            [
                Document("a.xhtml", paras("One.")),
                Document("pop-up.xhtml", paras("Aside."), linear: false),
                Document("appendix.xhtml", paras("Appendix."), linear: false),
                Document("loose.xhtml", paras("Loose."), inSpine: false),
            ],
            [
                Entry("I", "Text/a.xhtml"), Entry("Appendix", "Text/appendix.xhtml"),
                Entry("Loose", "Text/loose.xhtml"),
            ]
        ).importBook()

        #expect(outline(book) == [["I", "One."], ["Appendix", "Appendix."]])
        #expect(book.toc.map(\.title) == ["I", "Appendix"])
    }

    // MARK: The book itself

    @Test func theIdentifierIsTheFilesSHA256() throws {
        let data = try EPUBFixture(documents: oneChapter).data()
        let book = try withTemporaryFile(data) { try importEPUB(at: $0) }
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        #expect(book.id == digest)
    }

    @Test func aBookWithoutATitleIsNamedAfterItsFile() throws {
        var fixture = EPUBFixture(documents: oneChapter)
        fixture.title = nil
        let book = try withTemporaryFile(fixture.data(), name: "Moby Dick") {
            try importEPUB(at: $0)
        }
        #expect(book.title == "Moby Dick")
    }

    // MARK: Text encodings

    private static let accented = "<html><body><p>Café déjà.</p></body></html>"

    @Test(arguments: [
        Data([0xEF, 0xBB, 0xBF]) + Data(accented.utf8),
        Data([0xFF, 0xFE]) + accented.data(using: .utf16LittleEndian)!,
        Data([0xFE, 0xFF]) + accented.data(using: .utf16BigEndian)!,
        #"<?xml version="1.0" encoding="windows-1252"?>\#(accented)"#.data(using: .windowsCP1252)!,
        #"<html><head><meta charset=iso-8859-1></head><body><p>Café déjà.</p></body></html>"#
            .data(using: .isoLatin1)!,
        Data(accented.utf8),
        accented.data(using: .isoLatin1)!,
    ])
    func textIsDecodedByItsMarkDeclarationOrGuesswork(data: Data) throws {
        let book = try EPUBFixture(documents: [Document("a.xhtml", data: data)]).importBook()
        #expect(book.chapters.first?.paragraphs.map(\.text) == ["Café déjà."])
    }

    @Test(arguments: [
        #"<?xml version="1.0" encoding="windows-1252"?><html><body><p>It’s.</p></body></html>"#,
        #"<html><head><meta charset="windows-1252"></head><body><p>It’s.</p></body></html>"#,
    ])
    func aDeclaredEncodingIsHonoured(markup: String) throws {
        // The curly apostrophe's byte means something else in both fallbacks.
        let data = try #require(markup.data(using: .windowsCP1252))
        let book = try EPUBFixture(documents: [Document("a.xhtml", data: data)]).importBook()
        #expect(book.chapters.first?.paragraphs.map(\.text) == ["It’s."])
    }

    @Test func entryNamesAreReadAsUTF8EvenWhenNotMarkedSo() throws {
        var data = try fixture(
            [Document("é.xhtml", paras("One."))], [Entry("I", "Text/%C3%A9.xhtml")]
        ).data()
        // Clear the "names are UTF-8" flag in every local and directory header.
        for (signature, flags) in [([0x50, 0x4B, 0x03, 0x04], 7), ([0x50, 0x4B, 0x01, 0x02], 9)] {
            var from = data.startIndex
            while let found = data.range(of: Data(signature.map { UInt8($0) }), in: from..<data.endIndex) {
                data[found.lowerBound + flags] &= ~0x08
                from = found.upperBound
            }
        }
        #expect(try importing(data).chapters.map(\.title) == ["I"])
    }

    // MARK: Copy protection

    private static func encryption(_ algorithm: String, of uri: String) -> Data {
        Data(
            """
            <?xml version="1.0"?>
            <encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container"
                        xmlns:enc="http://www.w3.org/2001/04/xmlenc#">
              <enc:EncryptedData>
                <enc:EncryptionMethod Algorithm="\(algorithm)"/>
                <enc:CipherData><enc:CipherReference URI="\(uri)"/></enc:CipherData>
              </enc:EncryptedData>
            </encryption>
            """.utf8)
    }

    private static let aes = "http://www.w3.org/2001/04/xmlenc#aes128-cbc"

    @Test(arguments: ["OEBPS/Text/a.xhtml", "OEBPS/Text/%61.xhtml", "OEBPS/toc.ncx"])
    func encryptedContentIsCopyProtected(uri: String) {
        var book = EPUBFixture(documents: oneChapter)
        book.ncx = [Entry("I", "Text/a.xhtml")]
        book.files["META-INF/encryption.xml"] = Self.encryption(Self.aes, of: uri)
        #expect(throws: ImportError.copyProtected) { try book.importBook() }
    }

    @Test(arguments: ["META-INF/rights.xml", "META-INF/sinf.xml"])
    func rightsManagementWithAnythingEncryptedIsCopyProtected(rights: String) {
        var book = EPUBFixture(documents: oneChapter)
        book.files["META-INF/encryption.xml"] = Self.encryption(Self.aes, of: "OEBPS/image.jpg")
        book.files[rights] = Data("<rights/>".utf8)
        #expect(throws: ImportError.copyProtected) { try book.importBook() }
    }

    @Test(arguments: [
        "http://www.idpf.org/2008/embedding", "http://ns.adobe.com/pdf/enc#RC",
    ])
    func fontObfuscationAloneImportsNormally(algorithm: String) throws {
        var book = EPUBFixture(documents: oneChapter)
        book.files["META-INF/encryption.xml"] = Self.encryption(algorithm, of: "OEBPS/font.otf")
        book.files["META-INF/rights.xml"] = Data("<rights/>".utf8)
        #expect(try book.importBook().chapters.count == 1)
    }

    @Test func otherEncryptedResourcesWithoutRightsManagementAreLeftAlone() throws {
        var book = EPUBFixture(documents: oneChapter)
        book.files["META-INF/encryption.xml"] = Self.encryption(Self.aes, of: "OEBPS/song.mp3")
        #expect(try book.importBook().chapters.count == 1)
    }

    @Test func aBookInMemoryIsReadLikeAFile() throws {
        var fixture = EPUBFixture(documents: oneChapter)
        fixture.title = nil
        let data = try fixture.data()
        let book = try importEPUB(data: data, fileName: "Moby Dick")
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        #expect(book.id == digest)
        #expect(book.title == "Moby Dick")
    }

    @Test func aBookInMemoryCanBeGivenItsIdentifier() throws {
        let data = try EPUBFixture(documents: oneChapter).data()
        let book = try importEPUB(data: data, fileName: "book", id: "from-the-web")
        #expect(book.id == "from-the-web")
    }

    @Test func aBookInMemoryFailsLikeAFile() {
        #expect(throws: ImportError.notAnEPUB) {
            try importEPUB(data: Data("Just some text.".utf8), fileName: "book")
        }
        #expect(throws: ImportError.damaged) {
            try importEPUB(data: Data("PK and then nothing".utf8), fileName: "book")
        }
    }

    // MARK: Files that cannot be opened

    private func importing(_ data: Data) throws -> Book {
        try withTemporaryFile(data) { try importEPUB(at: $0) }
    }

    @Test func aTextFileIsNotAnEPUB() {
        #expect(throws: ImportError.notAnEPUB) { try importing(Data("Just some text.".utf8)) }
        #expect(throws: ImportError.notAnEPUB) { try importing(Data()) }
    }

    /// The book's bytes with one entry renamed, both where it is stored and in the directory.
    private func bookLacking(_ path: String) throws -> Data {
        var data = try EPUBFixture(documents: oneChapter).data()
        while let found = data.range(of: Data(path.utf8)) {
            data[found.lowerBound] = UInt8(ascii: "X")
        }
        return data
    }

    @Test func aZipWithoutAContainerIsNotAnEPUB() {
        #expect(throws: ImportError.notAnEPUB) {
            try importing(bookLacking("META-INF/container.xml"))
        }
    }

    @Test func aContainerNamingNoPackageIsDamaged() {
        var book = EPUBFixture(documents: oneChapter)
        book.files["META-INF/container.xml"] = Data("<container/>".utf8)
        #expect(throws: ImportError.damaged) { try book.importBook() }
    }

    @Test(arguments: [0.1, 0.5, 0.99])
    func aTruncatedZipIsDamaged(kept: Double) throws {
        let data = try EPUBFixture(documents: oneChapter).data()
        #expect(throws: ImportError.damaged) {
            try importing(data.prefix(Int(Double(data.count) * kept)))
        }
    }

    @Test(arguments: ["OEBPS/content.opf", "OEBPS/Text/a.xhtml"])
    func aMissingPartIsDamaged(path: String) {
        #expect(throws: ImportError.damaged) { try importing(bookLacking(path)) }
    }

    @Test func anEntryThatFailsItsChecksumIsDamaged() throws {
        var book = EPUBFixture(documents: oneChapter)
        // Stored as it is, so that changing a byte leaves the archive readable.
        book.compression = .none
        var data = try book.data()
        let words = try #require(data.range(of: Data("Some words.".utf8)))
        data[words.lowerBound] = UInt8(ascii: "T")
        #expect(throws: ImportError.damaged) { try importing(data) }
    }

    @Test func anOversizedEntryIsDamaged() {
        let huge = Data(repeating: UInt8(ascii: " "), count: 50 * 1024 * 1024 + 1)
        let book = EPUBFixture(documents: [Document("a.xhtml", data: huge)])
        #expect(throws: ImportError.damaged) { try book.importBook() }
    }

    @Test func moreTextAltogetherThanTheLimitIsDamaged() throws {
        // Neither file is too big by itself.
        let filler = String(repeating: "word ", count: 2_000)
        let book = EPUBFixture(
            documents: [Document("a.xhtml", paras(filler)), Document("b.xhtml", paras(filler))])

        try withTemporaryFile(book.data()) { url in
            _ = try importEPUB(at: url, maxTextSize: 25_000)
            #expect(throws: ImportError.damaged) {
                try importEPUB(at: url, maxTextSize: 15_000)
            }
        }
    }

    @Test func absurdlyDeepNestingIsDamaged() {
        let deep = String(repeating: "<div>", count: 600) + "Words."
        let book = EPUBFixture(documents: [Document("a.xhtml", deep)])
        #expect(throws: ImportError.damaged) { try book.importBook() }
    }

    @Test(arguments: ContentsFormat.allCases)
    private func anAbsurdlyDeepContentsListDoesNotCrash(format: ContentsFormat) {
        // Written out by hand: the fixture's own recursion could not go this deep.
        let levels = 20_000
        func nested(_ open: String, _ middle: String, _ close: String) -> String {
            String(repeating: open, count: levels) + middle + String(repeating: close, count: levels)
        }
        var book = fixture(oneChapter, [], as: format)
        switch format {
        case .nav:
            let list = nested("<ol><li>", #"<a href="Text/a.xhtml">Bottom</a>"#, "</li></ol>")
            book.files["OEBPS/nav.xhtml"] = Data(
                #"<html><body><nav epub:type="toc">\#(list)</nav></body></html>"#.utf8)
        case .ncx:
            let points = nested("<navPoint>", #"<content src="Text/a.xhtml"/>"#, "</navPoint>")
            book.files["OEBPS/toc.ncx"] = Data("<ncx><navMap>\(points)</navMap></ncx>".utf8)
        }
        #expect(throws: ImportError.damaged) { try book.importBook() }
    }

    @Test func anImageOnlyBookHasNoReadableText() {
        let book = EPUBFixture(documents: [
            Document("a.xhtml", #"<img src="page1.jpg"/>"#),
            Document("b.xhtml", #"<svg><image href="page2.jpg"/></svg>"#),
        ])
        #expect(throws: ImportError.noReadableText) { try book.importBook() }
    }
}
