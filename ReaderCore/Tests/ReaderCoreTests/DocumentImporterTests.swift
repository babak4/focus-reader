import Foundation
import Testing

@testable import ReaderCore

struct DocumentImporterTests {
    private let book = EPUBFixture(documents: [.init("one.xhtml", "<p>One.</p>")])

    private func importing(_ data: Data, extension ext: String) throws -> Book {
        try withTemporaryFile(data, extension: ext) { try importDocument(at: $0) }
    }

    @Test(arguments: ["epub", "pdf", "zip", ""])
    func anEPUBIsKnownByItsContentsWhateverItIsCalled(ext: String) throws {
        #expect(try importing(book.data(), extension: ext).title == "The Book")
    }

    @Test(arguments: ["epub", "EPUB"])
    func otherContentsUnderAnEPUBNameAreNotAnEPUB(ext: String) {
        #expect(throws: ImportError.notAnEPUB) {
            try importing(Data("Just some text.".utf8), extension: ext)
        }
        #expect(throws: ImportError.notAnEPUB) { try importing(Data(), extension: ext) }
    }

    @Test(arguments: ["pdf", "epub", "txt"])
    func aPDFIsKnownByItsContentsWhateverItIsCalled(ext: String) throws {
        let data = PDFFixture(pages: [drawnLines(["Words."])], title: "A PDF").data()
        #expect(try importing(data, extension: ext).title == "A PDF")
        #expect(try importing(Data("junk\n".utf8) + data, extension: ext).title == "A PDF")
    }

    @Test(arguments: ["pdf", "PDF"])
    func otherContentsUnderAPDFNameAreNotAPDF(ext: String) {
        #expect(throws: ImportError.notAPDF) {
            try importing(Data("Just some text.".utf8), extension: ext)
        }
        #expect(throws: ImportError.notAPDF) { try importing(Data(), extension: ext) }
    }

    @Test(arguments: ["txt", ""])
    func otherFilesAreNotSupported(ext: String) {
        #expect(throws: ImportError.unsupportedFormat) {
            try importing(Data("Just some text.".utf8), extension: ext)
        }
        #expect(throws: ImportError.unsupportedFormat) { try importing(Data(), extension: ext) }
    }

    @Test func aMissingFileGivesTheSystemsError() {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).epub")
        #expect {
            try importDocument(at: url)
        } throws: { error in
            !(error is ImportError)
        }
    }
}
