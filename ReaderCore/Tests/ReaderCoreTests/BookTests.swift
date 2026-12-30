import Foundation
import Testing

@testable import ReaderCore

struct BookTests {
    @Test func positionsOrderByChapterThenParagraphThenWord() {
        let ordered = [
            Position(chapter: 0, paragraph: 0, word: 0),
            Position(chapter: 0, paragraph: 0, word: 5),
            Position(chapter: 0, paragraph: 2, word: 0),
            Position(chapter: 1, paragraph: 0, word: 0),
        ]
        #expect(ordered.reversed().sorted() == ordered)
    }

    @Test func aParagraphBuiltByHandHasWordsAndSentences() {
        let paragraph = Paragraph(text: "One two. Three.")
        #expect(paragraph.kind == .text)
        #expect(paragraph.words.count == 3)
        #expect(paragraph.sentences == [0..<2, 2..<3])
        #expect(paragraph.emphasis.isEmpty)
    }

    @Test func anImageNoteHasNoWords() {
        let note = Paragraph(kind: .imageNote, text: "image skipped")
        #expect(note.words.isEmpty)
        #expect(note.sentences.isEmpty)
    }
}
