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

    private func book(contents positions: [(chapter: Int, paragraph: Int)]) -> Book {
        let toc = positions.map {
            TOCEntry(
                title: "", depth: 0,
                position: Position(chapter: $0.chapter, paragraph: $0.paragraph, word: 0))
        }
        return Book(id: "", title: "", chapters: [], toc: toc)
    }

    @Test func theContentsEntryBeingReadIsTheFurthestOneReachedInAnyOrder() {
        let book = book(contents: [(2, 0), (0, 0), (1, 0)])
        #expect(book.tocIndex(at: Position(chapter: 0, paragraph: 3, word: 1)) == 1)
        #expect(book.tocIndex(at: Position(chapter: 1, paragraph: 0, word: 0)) == 2)
        #expect(book.tocIndex(at: Position(chapter: 3, paragraph: 0, word: 0)) == 0)
    }

    @Test func ofContentsEntriesAtOnePlaceTheLaterOneIsBeingRead() {
        let book = book(contents: [(0, 0), (1, 0), (1, 0), (0, 2)])
        #expect(book.tocIndex(at: Position(chapter: 1, paragraph: 1, word: 0)) == 2)
    }

    @Test func noContentsEntryIsBeingReadAheadOfTheFirst() {
        let book = book(contents: [(1, 0)])
        #expect(book.tocIndex(at: Position(chapter: 0, paragraph: 0, word: 0)) == nil)
    }

    @Test func aParagraphBuiltByHandHasWordsAndSentences() {
        let paragraph = Paragraph(text: "One two. Three.")
        #expect(paragraph.kind == .text)
        #expect(paragraph.words.count == 3)
        #expect(paragraph.sentences == [0..<2, 2..<3])
        #expect(paragraph.emphasis.isEmpty)
    }

    @Test func aNumberedHeadingIsOneSentence() {
        let heading = Paragraph(kind: .heading, text: "1. The River Bank")
        #expect(heading.sentences == [0..<4])
    }

    @Test func aHeadingOfSeveralSentencesStaysWholeButBodyTextSplits() {
        #expect(Paragraph(kind: .heading, text: "He ran. She left.").sentences == [0..<4])
        #expect(Paragraph(text: "He ran. She left.").sentences == [0..<2, 2..<4])
    }

    @Test func aHeadingWithNoWordsHasNoSentences() {
        #expect(Paragraph(kind: .heading, text: " ").sentences.isEmpty)
    }

    @Test func anImageNoteHasNoWords() {
        let note = Paragraph(kind: .imageNote, text: "image skipped")
        #expect(note.words.isEmpty)
        #expect(note.sentences.isEmpty)
    }
}
